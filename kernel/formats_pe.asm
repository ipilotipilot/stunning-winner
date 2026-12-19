; PE32+ AMD64 console image. Always rebase to 4 MiB. All reads used to
; resolve RVAs come from immutable bytes, including when a relocation or IAT
; write aliases a later parser input. The mutable aliases are never executed
; until every directory, dependency, page range and symbol has passed.
%define PE_MAX_FILE 0x800000
%define PE_DLL_VA 0xd000000
%define PE_CALL 0x5000
%define PE_CAP 256
%define PE_STRIDE 16

fmt_pe:
    mov dword [format_kind],U_PE
    mov dword [pe_fixups],0
    mov dword [pe_links],0
    mov dword [pe_modules],0
    mov ebx,[r12+60]
    cmp ebx,64
    jb fmt_fail
    lea rax,[rbx+264]
    cmp rax,r13
    ja fmt_fail
    add rbx,r12
    cmp dword [rbx],0x4550
    jne fmt_fail
    cmp word [rbx+4],0x8664
    jne fmt_wrong_arch
    movzx r15d,word [rbx+6]
    test r15d,r15d
    jz fmt_fail
    cmp r15d,FMT_MAX_SEG-1
    ja fmt_fail
    cmp word [rbx+20],240
    jne fmt_unsupported
    movzx eax,word [rbx+22]
    and eax,0x3002                    ; no SYS, no DLL as process
    cmp eax,2
    jne fmt_unsupported
    add rbx,24
    mov [pe_opt],rbx
    cmp word [rbx],0x20b
    jne fmt_unsupported
    cmp word [rbx+68],3              ; IMAGE_SUBSYSTEM_WINDOWS_CUI
    jne fmt_subsystem
    cmp dword [rbx+32],4096
    jne fmt_unsupported
    mov eax,[rbx+36]
    cmp eax,512
    jb fmt_fail
    cmp eax,4096
    ja fmt_fail
    lea edx,[rax-1]
    test eax,edx
    jnz fmt_fail
    mov [pe_file_mask],edx
    cmp dword [rbx+108],16
    jne fmt_unsupported
    mov eax,[rbx+56]
    test eax,4095
    jnz fmt_fail
    cmp eax,PE_MAX_FILE
    ja fmt_fail
    cmp eax,8192
    jb fmt_fail
    mov [pe_size],eax
    mov rax,[rbx+24]
    test ax,0xffff
    jnz fmt_fail
    mov rcx,0x00007fffff000000
    cmp rax,rcx
    ja fmt_fail
    mov [pe_preferred],rax
    mov eax,[rbx+16]
    cmp eax,[pe_size]
    jae fmt_fail
    add eax,FMT_WIN_BASE
    mov [format_entry],rax
    mov esi,[rbx+60]
    test esi,edx
    jnz fmt_fail
    cmp rsi,r13
    ja fmt_fail
    cmp esi,4096
    ja fmt_unsupported
    mov r14,rbx
    sub r14,r12
    imul eax,r15d,40
    lea rax,[rax+r14+240]
    cmp rax,rsi
    ja fmt_fail
    mov [pe_headers],esi
    mov edi,FMT_WIN_BASE
    mov r8,rsi
    xor edx,edx
    xor ecx,ecx
    call fmt_segment
    ; Reject delayed imports, TLS callbacks, CLR and bound images rather
    ; than launching with partially initialized runtime state.
    cmp qword [rbx+112+9*8],0
    jne fmt_tls
    cmp qword [rbx+112+11*8],0
    jne fmt_unsupported
    cmp qword [rbx+112+13*8],0
    jne fmt_unsupported
    cmp qword [rbx+112+14*8],0
    jne fmt_managed
    cmp qword [rbx+112+15*8],0
    jne fmt_fail
    add rbx,240
    mov r14d,4096
.section:
    mov edi,[rbx+12]
    cmp edi,r14d
    jb fmt_fail
    test edi,4095
    jnz fmt_fail
    mov r8d,[rbx+16]
    mov ecx,[rbx+20]
    test r8d,r8d
    jz .empty
    cmp ecx,[pe_headers]
    jb fmt_fail
    test ecx,[pe_file_mask]
    jnz fmt_fail
    test r8d,[pe_file_mask]
    jnz fmt_fail
    ; No two file sections may point at overlapping source bytes.
    mov r10,[pe_opt]
    add r10,240
.raw:
    cmp r10,rbx
    je .empty
    mov eax,[r10+16]
    test eax,eax
    jz .skip
    mov edx,[r10+20]
    add rax,rdx
    cmp rcx,rax
    jae .skip
    lea rax,[rcx+r8]
    cmp rdx,rax
    jb fmt_fail
.skip:
    add r10,40
    jmp .raw
.empty:
    mov esi,[rbx+8]
    cmp rsi,r8
    cmovb rsi,r8
    lea rax,[rdi+rsi+4095]
    and rax,-4096
    cmp rax,PE_MAX_FILE
    ja fmt_fail
    cmp eax,[pe_size]
    ja fmt_fail
    mov r14d,eax
    add edi,FMT_WIN_BASE
    mov eax,[rbx+36]
    test eax,0x10000000              ; shared user sections not provided
    jnz fmt_unsupported
    shr eax,29
    xor edx,edx
    cmp eax,2                        ; readable
    je .save
    inc edx
    cmp eax,3                        ; RX
    je .save
    inc edx
    cmp eax,6                        ; RW
    jne fmt_bad_protection
.save:
    call fmt_segment
    add rbx,40
    dec r15d
    jnz .section
    cmp r14d,[pe_size]
    jne fmt_fail
    ; Validate every nonempty data directory, including non-loaded
    ; certificate data, whose address is a file offset instead of an RVA.
    xor ebx,ebx
    mov r14,[pe_opt]
.directory:
    mov eax,[r14+112+rbx*8]
    mov ecx,[r14+116+rbx*8]
    test eax,eax
    jnz .sized
    test ecx,ecx
    jnz fmt_fail
    jmp .next
.sized:
    test ecx,ecx
    jz fmt_fail
    cmp ebx,4
    jne .rva
    test eax,7
    jnz fmt_fail
    add rax,rcx
    cmp rax,r13
    ja fmt_fail
    jmp .next
.rva:
    call pe_span
.next:
    inc ebx
    cmp ebx,16
    jb .directory
    jmp fmt_ready

; RAX RVA + ECX length. Returns an immutable file pointer in RAX, the
; corresponding kernel alias in RDX and region descriptor in R11. No
; untrusted read may use the zero-filled portion beyond SizeOfRawData.
pe_span:
    cmp rax,PE_MAX_FILE
    jae fmt_fail
    add rax,FMT_WIN_BASE
    mov r10d,[format_count]
    mov r11d,format_segments
.loop:
    mov r8,rax
    sub r8,[r11]
    jc .next
    cmp r8,[r11+24]
    jae .next
    mov r9,[r11+24]
    sub r9,r8
    cmp rcx,r9
    ja fmt_fail
    mov rdx,[r11+40]
    add rdx,r8
    mov rax,[r11+16]
    add rax,r8
    add rax,r12
    ret
.next:
    add r11,FMT_STRIDE
    dec r10d
    jnz .loop
    jmp fmt_fail

; NUL-terminated printable ASCII name, 1..96 bytes in the file.
pe_name:
    mov ecx,1
    call pe_span
    cmp r9,97
    jbe .bounded
    mov r9d,97
.bounded:
    xor ecx,ecx
.char:
    cmp rcx,r9
    jae fmt_fail
    mov dl,[rax+rcx]
    test dl,dl
    jz .end
    cmp dl,33
    jb fmt_fail
    cmp dl,126
    ja fmt_fail
    inc ecx
    jmp .char
.end:
    test ecx,ecx
    jz fmt_fail
    ret

fmt_pe_apply:
    mov rbx,[pe_opt]
    mov eax,[rbx+112+5*8]
    mov ecx,[rbx+116+5*8]
    test eax,eax
    jnz .reloc
    cmp qword [pe_preferred],FMT_WIN_BASE
    jne fmt_no_reloc
    jmp pe_imports
.reloc:
    call pe_span
    mov rbx,rax
    lea r14,[rax+rcx]
.block:
    cmp rbx,r14
    je pe_imports
    lea rax,[rbx+8]
    cmp rax,r14
    ja fmt_fail
    mov edi,[rbx]
    test edi,4095
    jnz fmt_fail
    cmp edi,[pe_size]
    jae fmt_fail
    mov ecx,[rbx+4]
    test ecx,3
    jnz fmt_fail
    cmp ecx,8
    jb fmt_fail
    lea r15,[rbx+rcx]
    cmp r15,r14
    ja fmt_fail
    add rbx,8
.fixup:
    cmp rbx,r15
    je .block
    movzx eax,word [rbx]
    add rbx,2
    mov edx,eax
    shr edx,12
    jz .fixup
    cmp edx,10                        ; IMAGE_REL_BASED_DIR64
    jne fmt_no_reloc
    and eax,4095
    add rax,rdi
    mov ecx,8
    call pe_span
    cmp r11d,format_segments
    je fmt_fail
    mov rax,[rax]
    sub rax,[pe_preferred]
    jc fmt_fail
    mov ecx,[pe_size]
    cmp rax,rcx
    jae fmt_fail
    add rax,FMT_WIN_BASE
    mov [rdx],rax
    inc dword [pe_fixups]
    cmp dword [pe_fixups],65536
    ja fmt_unsupported
    jmp .fixup

%include "kernel/imports.asm"
pe_opt dq 0
pe_preferred dq 0
pe_size dd 0
pe_headers dd 0
pe_file_mask dd 0
pe_fixups dd 0
pe_links dd 0
pe_modules dd 0
