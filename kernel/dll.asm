; One optional, separately stored PE32+ DLL per process. Fixed base or
; DIR64 fixups, no entry routine, direct exports, no further dependencies.
; A failed dynamic load releases exactly the mappings it created.
section .bss
dll_filename resb 64
dll_preferred resq 1
dll_reloc_rva resd 1
dll_reloc_size resd 1
section .text
pe_dll_open:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,[build_proc]
    mov rsi,rdi
    mov edi,dll_filename
    mov dword [rdi],'/bin'
    mov byte [rdi+4],'/'
    add edi,5
    xor ecx,ecx
.name:
    lodsb
    test al,al
    jz .check
    cmp ecx,47
    jae .bad
    call term_fold
    cmp al,'a'
    jb .num
    cmp al,'z'
    jbe .store
.num:
    cmp al,'0'
    jb .other
    cmp al,'9'
    jbe .store
.other:
    cmp al,'_'
    je .store
    cmp al,'-'
    je .store
    cmp al,'.'
    jne .bad
.store:
    stosb
    inc ecx
    jmp .name
.check:
    cmp ecx,5
    jb .bad
    cmp dword [rdi-4],'.dll'
    jne .bad
    mov byte [rdi],0
    cmp qword [rbx+P_DLL],0
    je .load
    mov esi,dll_filename+5
    lea rdi,[rbx+P_DLL_NAME]
    call term_equal
    jne .bad
    mov eax,PE_DLL_VA
    jmp .out
.load:
    mov esi,dll_filename
    mov ecx,0x200000
    call vfs_load
    jc .bad
    mov r12,rax
    mov r13,rdx
    mov ebp,[rbx+P_MCOUNT]
    cmp r13,0x100
    jb .release
    cmp word [r12],'MZ'
    jne .release
    mov eax,[r12+60]
    cmp eax,64
    jb .release
    lea rdx,[rax+264]
    cmp rdx,r13
    ja .release
    lea r14,[r12+rax]
    cmp dword [r14],0x4550
    jne .release
    cmp word [r14+4],0x8664
    jne .release
    movzx r15d,word [r14+6]
    test r15d,r15d
    jz .release
    cmp r15d,8
    ja .release
    cmp word [r14+20],240
    jne .release
    movzx eax,word [r14+22]
    and eax,0x3002
    cmp eax,0x2002
    jne .release
    add r14,24
    cmp word [r14],0x20b
    jne .release
    cmp dword [r14+16],0
    jne .release
    mov rax,[r14+24]
    test ax,0xffff
    jnz .release
    mov [dll_preferred],rax
    cmp dword [r14+32],4096
    jne .release
    cmp dword [r14+36],4096
    jne .release
    cmp dword [r14+60],4096
    jne .release
    imul eax,r15d,40
    add rax,rdx
    cmp eax,4096
    ja .release
    cmp r13,4096
    jb .release
    mov eax,[r14+56]
    test eax,4095
    jnz .release
    cmp eax,0x200000
    ja .release
    mov [rbx+P_DLL_SIZE],rax
    cmp dword [r14+108],16
    jne .release
    mov eax,[r14+112]
    cmp eax,4096
    jb .release
    mov [rbx+P_DLL_EXPORT],eax
    mov edx,[r14+116]
    cmp edx,40
    jb .release
    mov [rbx+P_DLL_EXPORT_LEN],edx
    add rax,rdx
    cmp rax,[rbx+P_DLL_SIZE]
    ja .release
    mov ecx,4
    lea rdi,[r14+120]
    xor eax,eax
    repe scasq
    jne .release
    mov rax,[rdi]
    mov [dll_reloc_rva],rax
    add rdi,8
    xor eax,eax
    mov ecx,10
    repe scasq
    jne .release
    ; Fixed DLL sections have equal raw/virtual offsets and size.
    mov edi,PE_DLL_VA
    mov esi,4096
    xor edx,edx
    call user_map
    test eax,eax
    jz .release
    mov rdi,rax
    mov rsi,r12
    mov ecx,512
    rep movsq
    add r14,240
.section:
    mov edi,[r14+12]
    cmp edi,4096
    jb .release
    cmp edi,[r14+20]
    jne .release
    mov esi,[r14+8]
    cmp esi,[r14+16]
    jne .release
    lea rax,[rdi+rsi]
    cmp rax,r13
    ja .release
    cmp rax,[rbx+P_DLL_SIZE]
    ja .release
    mov eax,[r14+36]
    shr eax,29
    cmp eax,2
    jb .release
    cmp eax,3
    ja .release
    lea edx,[rax-2]
    add edi,PE_DLL_VA
    call user_map
    test eax,eax
    jz .release
    mov rdi,rax
    mov esi,[r14+20]
    add rsi,r12
    mov ecx,[r14+16]
    rep movsb
    add r14,40
    dec r15d
    jnz .section
    call pe_dll_relocate
    jc .release
    mov eax,[rbx+P_DLL_EXPORT]
    mov esi,[rbx+P_DLL_EXPORT_LEN]
    call pe_export_span
    test eax,eax
    jz .release
    cmp dword [rax+16],0
    je .release
    mov ecx,[rax+20]
    test ecx,ecx
    jz .release
    cmp ecx,256
    ja .release
    cmp [rax+24],ecx
    ja .release
    cmp dword [rax+24],0
    je .release
    mov qword [rbx+P_DLL],PE_DLL_VA
    mov esi,dll_filename+5
    lea rdi,[rbx+P_DLL_NAME]
.copy:
    lodsb
    stosb
    test al,al
    jnz .copy
    mov rdi,r12
    call kfree
    mov eax,PE_DLL_VA
    jmp .out
.release:
    cmp [rbx+P_MCOUNT],ebp
    jbe .discard
    imul eax,ebp,MAP_BYTES
    mov rdi,[rbx+P_MAP+rax]
    call user_drop
    jmp .release
.discard:
    mov rdi,r12
    call kfree
.bad:
    xor eax,eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; RBX process, RAX RVA, RSI length. R9 contains bytes remaining on success.
pe_export_span:
    cmp rax,[rbx+P_DLL_SIZE]
    jae .bad
    lea rdx,[rax+rsi]
    cmp rdx,[rbx+P_DLL_SIZE]
    ja .bad
    lea rdi,[rax+PE_DLL_VA]
    xor edx,edx
    jmp user_span
.bad:
    xor eax,eax
    ret

; In this profile payload and file offsets are identical. Read fixup
; records from immutable source bytes, never from a modified guest page.
pe_dll_relocate:
    mov eax,[dll_reloc_rva]
    mov esi,[dll_reloc_size]
    test eax,eax
    jnz .present
    test esi,esi
    jnz .bad
    cmp qword [dll_preferred],PE_DLL_VA
    jne .bad
    clc
    ret
.present:
    cmp esi,8
    jb .bad
    lea r14,[r12+rax]
    lea r15,[r14+rsi]
    lea rcx,[r12+r13]
    cmp r15,rcx
    ja .bad
    call pe_export_span
    test eax,eax
    jz .bad
.block:
    cmp r14,r15
    je .ok
    lea rax,[r14+8]
    cmp rax,r15
    ja .bad
    mov eax,[r14]
    test eax,4095
    jnz .bad
    cmp rax,[rbx+P_DLL_SIZE]
    jae .bad
    mov ecx,[r14+4]
    cmp ecx,8
    jb .bad
    test ecx,3
    jnz .bad
    lea r10,[r14+rcx]
    cmp r10,r15
    ja .bad
    mov r11d,eax
    add r14,8
.entry:
    cmp r14,r10
    je .block
    movzx eax,word [r14]
    add r14,2
    mov edx,eax
    shr edx,12
    jz .entry
    cmp edx,10
    jne .bad
    and eax,4095
    add rax,r11
    cmp eax,4096
    jb .bad
    lea rdx,[rax+8]
    cmp rdx,r13
    ja .bad
    mov esi,8
    push rax
    call pe_export_span
    pop rdx
    test eax,eax
    jz .bad
    mov rdx,[r12+rdx]
    sub rdx,[dll_preferred]
    jc .bad
    cmp rdx,[rbx+P_DLL_SIZE]
    jae .bad
    add rdx,PE_DLL_VA
    mov [rax],rdx
    jmp .entry
.bad:
    stc
    ret
.ok:
    clc
    ret

pe_dll_symbol:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r14,rdi
    mov rbx,[build_proc]
    cmp qword [rbx+P_DLL],PE_DLL_VA
    jne .bad
    mov eax,[rbx+P_DLL_EXPORT]
    mov esi,40
    call pe_export_span
    test eax,eax
    jz .bad
    mov r12,rax
    mov r15d,[r12+24]
    cmp r15d,256
    ja .bad
    mov eax,[r12+32]
    lea esi,[r15*4]
    call pe_export_span
    test eax,eax
    jz .bad
    mov r13,rax
.next:
    test r15d,r15d
    jz .bad
    dec r15d
    mov eax,[r13+r15*4]
    mov esi,1
    call pe_export_span
    test eax,eax
    jz .bad
    xor ecx,ecx
.char:
    cmp rcx,r9
    jae .bad
    cmp ecx,97
    jae .bad
    mov dl,[r14+rcx]
    cmp dl,[rax+rcx]
    jne .next
    inc ecx
    test dl,dl
    jnz .char
    mov eax,[r12+36]
    lea rax,[rax+r15*2]
    mov esi,2
    call pe_export_span
    test eax,eax
    jz .bad
    movzx edx,word [rax]
    cmp edx,[r12+20]
    jae .bad
    mov eax,[r12+28]
    lea rax,[rax+rdx*4]
    mov esi,4
    call pe_export_span
    test eax,eax
    jz .bad
    mov r13d,[rax]
    cmp r13,[rbx+P_DLL_SIZE]
    jae .bad
    mov eax,r13d
    sub eax,[rbx+P_DLL_EXPORT]
    cmp eax,[rbx+P_DLL_EXPORT_LEN]
    jb .bad                        ; no forwarded exports
    lea edi,[r13+PE_DLL_VA]
    mov esi,1
    mov edx,U_X
    call user_span
    test eax,eax
    jz .bad
    lea eax,[r13+PE_DLL_VA]
    jmp .out
.bad:
    xor eax,eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
