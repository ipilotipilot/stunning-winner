; Resolve only named imports. Ordinals and forwarded exports are rejected.
; The IAT is always private to the process. Generated thunks perform a
; Win64-to-kernel register shuffle and SYSCALL, with page permissions RX.
pe_kernel_name db 'kernel32.dll',0
pe_iat_rva dd 0
pe_int_rva dd 0
pe_module dd 0
pe_iat_ptr dq 0
pe_dep_error times 144 db 0
pe_lib_label db 'Missing or incompatible DLL: ',0
pe_fn_label db 'Unresolved PE import: ',0

pe_imports:
    mov rbx,[build_proc]
    mov qword [rbx+P_FORMAT_BASE],FMT_WIN_BASE
    mov eax,[pe_size]
    mov [rbx+P_FORMAT_SIZE],rax
    mov rbx,[pe_opt]
    mov eax,[rbx+112+8]
    mov ecx,[rbx+116+8]
    test eax,eax
    jz .done
    call pe_span
    mov rbx,rax
    lea r14,[rbx+rcx]
    call pe_thunks
.descriptor:
    lea rax,[rbx+20]
    cmp rax,r14
    ja fmt_fail
    mov eax,[rbx+12]
    test eax,eax
    jnz .import
    mov rax,[rbx]
    or rax,[rbx+8]
    mov ecx,[rbx+16]
    or rax,rcx
    jnz fmt_fail
.done:
    ret
.import:
    inc dword [pe_modules]
    cmp dword [pe_modules],16
    ja fmt_unsupported
    call pe_name
    mov rsi,rax
    mov edi,pe_kernel_name
    call term_equal
    mov dword [pe_module],FMT_DLL_BASE
    je .tables
    push rsi
    mov rdi,rsi
    call pe_dll_open
    pop rsi
    test eax,eax
    jz pe_missing_library
    mov [pe_module],eax
.tables:
    mov eax,[rbx+16]
    test eax,eax
    jz fmt_fail
    test eax,7
    jnz fmt_fail
    mov [pe_iat_rva],eax
    mov edx,[rbx]
    test edx,edx
    cmovnz eax,edx
    test eax,7
    jnz fmt_fail
    mov [pe_int_rva],eax
.next:
    mov eax,[pe_int_rva]
    mov ecx,8
    call pe_span
    mov r15,[rax]
    mov eax,[pe_iat_rva]
    call pe_span
    cmp dword [r11+32],2
    jne fmt_bad_protection
    mov [pe_iat_ptr],rdx
    test r15,r15
    jz .advance
    js fmt_unsupported
    cmp r15,PE_MAX_FILE-2
    jae fmt_fail
    mov rax,r15
    mov ecx,3
    call pe_span
    lea rax,[r15+2]
    call pe_name
    mov rsi,rax
    cmp dword [pe_module],FMT_DLL_BASE
    jne .export
    call pe_kernel_proc
    jmp .bind
.export:
    mov rdi,rsi
    push rsi
    call pe_dll_symbol
    pop rsi
.bind:
    test eax,eax
    jz pe_missing_symbol
    mov rdx,[pe_iat_ptr]
    mov [rdx],rax
    inc dword [pe_links]
    cmp dword [pe_links],PE_CAP
    ja fmt_unsupported
    add dword [pe_iat_rva],8
    add dword [pe_int_rva],8
    jmp .next
.advance:
    mov qword [rdx],0
    add rbx,20
    jmp .descriptor

pe_missing_library:
    mov edi,pe_lib_label
    jmp pe_diagnostic
pe_missing_symbol:
    mov edi,pe_fn_label
pe_diagnostic:
    mov rdx,rsi
    mov rsi,rdi
    mov edi,pe_dep_error
.prefix:
    lodsb
    test al,al
    jz .name
    stosb
    jmp .prefix
.name:
    mov rsi,rdx
    mov ecx,97
.copy:
    lodsb
    stosb
    test al,al
    jz .end
    loop .copy
    mov byte [rdi],0
.end:
    mov dword [format_error],pe_dep_error
    jmp fmt_fail

; Write a page once via supervisor mapping. Guest never has write access.
pe_thunks:
    mov edi,FMT_DLL_BASE
    mov esi,4096
    mov edx,1
    call user_map
    test eax,eax
    jz fmt_oom
    mov rdi,rax
    mov rdx,[build_proc]
    mov [rdx+P_THUNKS],rax
    mov ecx,4096/4
    mov eax,0xcccccccc
    rep stosd
    sub rdi,4096
    xor ecx,ecx
.loop:
    mov dword [rdi],0xb8ca8949      ; mov r10,rcx / mov eax,imm32
    lea eax,[rcx+PE_CALL]
    mov [rdi+4],eax
    mov dword [rdi+8],0xccc3050f    ; syscall / ret / int3
    inc ecx
    add rdi,PE_STRIDE
    cmp ecx,WIN_COUNT
    jb .loop
    ret

; RSI immutable, validated C string -> RAX guest thunk or zero.
pe_kernel_proc:
    push rsi
    push rdi
    xor ecx,ecx
.find:
    mov edi,[win_exports+rcx*8]
    push rsi
.match:
    lodsb
    cmp al,[rdi]
    jne .next
    inc rdi
    test al,al
    jnz .match
    pop rsi
    imul eax,ecx,PE_STRIDE
    add eax,FMT_DLL_BASE
    jmp .end
.next:
    pop rsi
    inc ecx
    cmp ecx,WIN_COUNT
    jb .find
    xor eax,eax
.end:
    pop rdi
    pop rsi
    ret
%include "kernel/dll.asm"
