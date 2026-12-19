; Read-only image parser + Ring 3 segment loader. Called by the serialized
; exec service. No guest program runs until format_load returns success.
; RDI = immutable kernel buffer, RSI = length. SysV nonvolatile GPRs preserved.
; On success RAX = entry, EDX = format. On failure RAX = EDX = 0, and the
; caller must discard the unstarted address space, including partial mappings.
%define FMT_MAX_SEG 16
%define FMT_MAX_MEM 0x800000
%define FMT_WIN_BASE 0x400000
%define FMT_DLL_BASE 0xf000000
%define FMT_STRIDE 48
%define FMT_MACH_BASE 0x100000000
%define FMT_MACH_END  0x110000000

format_identify:
    xor eax,eax
    jmp fmt_begin
format_load:
    mov eax,1
fmt_begin:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbp,rsp
    cld
    mov [fmt_do_map],eax
    mov [fmt_input],rdi
    mov [fmt_length],rsi
    mov r12,rdi
    mov r13,rsi
    mov dword [format_error],fmt_invalid
    mov dword [format_count],0
    mov dword [format_kind],0
    mov qword [format_base],-1
    mov qword [format_entry],0
    mov qword [fmt_total],0
    test rdi,rdi
    jz fmt_fail
    cmp rsi,64
    jb fmt_fail
    cmp rsi,0x2000000
    ja fmt_fail
    add rdi,rsi
    jc fmt_fail
    cmp dword [r12],0x464c457f
    je fmt_elf
%ifdef RUNTIME_COMPAT
    cmp word [r12],'MZ'
    je fmt_pe
    cmp dword [r12],0xfeedfacf
    je fmt_mach
%endif
fmt_unsupported:
    mov dword [format_error],fmt_not_supported
    jmp fmt_fail
%macro FMT_ERROR 2
%1:
    mov dword [format_error],%1 %+ _msg
    jmp fmt_fail
%1 %+ _msg db %2,0
%endmacro
FMT_ERROR fmt_wrong_arch, 'Unsupported CPU architecture for this image'
FMT_ERROR fmt_subsystem, 'Unsupported PE subsystem (console x64 only)'
FMT_ERROR fmt_tls, 'PE static TLS or callbacks not supported'
FMT_ERROR fmt_managed, 'CLR runtime unavailable'
FMT_ERROR fmt_no_reloc, 'PE needs valid DIR64 relocation data'
FMT_ERROR fmt_bad_protection, 'Invalid section rights (W+X refused)'
FMT_ERROR fmt_elf_linker, 'ELF requires dynamic linker or shared objects'
FMT_ERROR fmt_macho_linker, 'Mach-O requires dyld or a library'
%unmacro FMT_ERROR 2
fmt_fail:
    xor eax,eax
    xor edx,edx
    mov dword [format_kind],0
    mov qword [format_entry],0
    mov dword [format_count],0
fmt_restore:
    mov rsp,rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; Register a page-aligned load region. RDI=VA, RSI=memory bytes,
; RDX=protection, RCX=file offset, R8=file bytes. Keeps RBX,R12..R15.
fmt_segment:
    test rsi,rsi
    jz fmt_fail
    cmp rsi,FMT_MAX_MEM
    ja fmt_fail
    cmp r8,rsi
    ja fmt_fail
    cmp rcx,r13
    ja fmt_fail
    lea rax,[rcx+r8]
    cmp rax,r13
    ja fmt_fail
    test edi,4095
    jnz fmt_fail
    add rsi,4095
    and rsi,-4096
    add [fmt_total],rsi
    cmp qword [fmt_total],FMT_MAX_MEM
    ja fmt_fail
    mov r9,rdi
    add r9,rsi
    jc fmt_fail
    cmp rdi,0x400000
    jb fmt_fail
    cmp r9,0x10000000
    jbe .address_ok
    mov rax,FMT_MACH_BASE
    cmp rdi,rax
    jb fmt_fail
    mov rax,FMT_MACH_END
    cmp r9,rax
    ja fmt_fail
.address_ok:
    mov r10d,[format_count]
    cmp r10d,FMT_MAX_SEG
    jae fmt_fail
    lea r11,[format_segments]
.check:
    test r10d,r10d
    jz .store
    cmp r9,[r11]
    jbe .advance
    mov rax,[r11]
    add rax,[r11+8]
    cmp rdi,rax
    jb fmt_fail
.advance:
    add r11,FMT_STRIDE
    dec r10d
    jmp .check
.store:
    cmp rdi,[format_base]
    jae .save
    mov [format_base],rdi
.save:
    mov [r11],rdi
    mov [r11+8],rsi
    mov [r11+16],rcx
    mov [r11+24],r8
    mov [r11+32],rdx
    mov qword [r11+40],0
    inc dword [format_count]
    ret

fmt_ready:
    mov r15d,[format_count]
    lea rbx,[format_segments]
    mov rax,[format_entry]
.entry:
    test r15d,r15d
    jz fmt_fail
    cmp dword [rbx+32],1
    jne .next
    mov rdx,rax
    sub rdx,[rbx]
    jb .next
    cmp rdx,[rbx+24]
    jb .verified
.next:
    add rbx,FMT_STRIDE
    dec r15d
    jmp .entry
.verified:
    cmp dword [fmt_do_map],0
    je .finish
    mov r15d,[format_count]
    lea rbx,[format_segments]
.map:
    mov rdi,[rbx]
    mov rsi,[rbx+8]
    mov edx,[rbx+32]
    call user_map
    test rax,rax
    jz fmt_oom
    mov [rbx+40],rax
    mov rdi,rax
    mov rsi,[rbx+16]
    add rsi,r12
    mov rcx,[rbx+24]
    rep movsb
    add rbx,FMT_STRIDE
    dec r15d
    jnz .map
%ifdef RUNTIME_COMPAT
    cmp dword [format_kind],3
    jne .finish
    call fmt_pe_apply
%endif
.finish:
    mov rax,[format_entry]
    mov edx,[format_kind]
    mov dword [format_error],fmt_ok
    jmp fmt_restore
fmt_oom:
    mov dword [format_error],fmt_no_memory
    jmp fmt_fail

; ELF64 ET_EXEC. PT_INTERP and PT_DYNAMIC require a dynamic linker.
fmt_elf:
    cmp word [r12+4],0x102
    jne fmt_unsupported
    cmp byte [r12+6],1
    jne fmt_fail
    cmp word [r12+18],62
    jne fmt_wrong_arch
    cmp word [r12+16],3
    je fmt_elf_linker
    cmp word [r12+16],2
    jne fmt_unsupported
    cmp dword [r12+20],1
    jne fmt_fail
    cmp dword [r12+52],0x00380040
    jne fmt_fail
    movzx eax,byte [r12+7]
    mov dword [format_kind],1
    cmp eax,0xfa
    je .abi
%ifndef RUNTIME_COMPAT
    jmp fmt_unsupported
%endif
    mov dword [format_kind],2
    cmp eax,3
    je .abi
    test eax,eax
    jnz fmt_unsupported
.abi:
    mov rax,[r12+24]
    mov [format_entry],rax
    movzx ecx,word [r12+60]
    mov rbx,[r12+40]
    test ecx,ecx
    jnz .sections
    test rbx,rbx
    jnz fmt_unsupported
    jmp .phdr
.sections:
    cmp word [r12+58],64
    jne fmt_fail
    cmp rbx,64
    jb fmt_fail
    cmp rbx,r13
    ja fmt_fail
    cmp [r12+62],cx
    jae fmt_fail
    mov eax,ecx
    shl eax,6
    add rax,rbx
    cmp rax,r13
    ja fmt_fail
    add rbx,r12
.section:
    cmp dword [rbx+4],8           ; SHT_NOBITS has no file payload
    je .skip
    mov rax,[rbx+24]
    add rax,[rbx+32]
    jc fmt_fail
    cmp rax,r13
    ja fmt_fail
.skip:
    add rbx,64
    dec ecx
    jnz .section
.phdr:
    movzx r15d,word [r12+56]
    test r15d,r15d
    jz fmt_fail
    cmp r15d,64
    ja fmt_fail
    mov rbx,[r12+32]
    cmp rbx,64
    jb fmt_fail
    cmp rbx,r13
    ja fmt_fail
    imul eax,r15d,56
    add rax,rbx
    cmp rax,r13
    ja fmt_fail
    add rbx,r12
.loop:
    mov eax,[rbx]
    cmp eax,1
    je .load
    cmp eax,0x6474e551             ; GNU_STACK
    jne .other
    test byte [rbx+4],1
    jnz fmt_fail
    jmp .next
.other:
    cmp eax,2
    je fmt_elf_linker
    cmp eax,3
    je fmt_elf_linker
    test eax,eax
    jz .next
    cmp eax,4                     ; PT_NOTE
    je .next
    cmp eax,6                     ; PT_PHDR
    je .next
    cmp eax,0x6474e550             ; GNU_EH_FRAME
    je .next
    cmp eax,0x6474e553             ; GNU_PROPERTY
    je .next
    jmp fmt_unsupported
.load:
    mov edx,[rbx+4]
    and edx,~3
    cmp edx,4
    jne fmt_fail
    mov edx,[rbx+4]
    and edx,3
    cmp edx,3
    je fmt_bad_protection
    mov rax,[rbx+48]
    test rax,rax
    jz .align_ok
    lea rsi,[rax-1]
    test rax,rsi
    jnz fmt_fail
    mov rax,[rbx+16]
    sub rax,[rbx+8]
    test rax,rsi
    jnz fmt_fail
.align_ok:
    mov rdi,[rbx+16]
    mov rcx,[rbx+8]
    mov r8,[rbx+32]
    mov rsi,[rbx+40]
    call fmt_segment
.next:
    add rbx,56
    dec r15d
    jnz .loop
    jmp fmt_ready

; Static x86-64 MH_EXECUTE. __PAGEZERO is never mapped.
%ifdef RUNTIME_COMPAT
fmt_mach:
    mov dword [format_kind],4
    cmp dword [r12+4],0x01000007
    jne fmt_wrong_arch
    cmp dword [r12+12],2
    jne fmt_unsupported
    mov r15d,[r12+16]
    test r15d,r15d
    jz fmt_fail
    cmp r15d,64
    ja fmt_fail
    mov r14d,[r12+20]
    add r14,32
    cmp r14,r13
    ja fmt_fail
    add r14,r12
    lea rbx,[r12+32]
.loop:
    lea rax,[rbx+8]
    cmp rax,r14
    ja fmt_fail
    mov ecx,[rbx+4]
    cmp ecx,8
    jb fmt_fail
    test cl,7
    jnz fmt_fail
    lea rax,[rbx+rcx]
    cmp rax,r14
    ja fmt_fail
    mov eax,[rbx]
    cmp eax,0x19
    je .seg
    cmp eax,5
    je .thread
    cmp eax,0x80000028
    je .main
    cmp eax,0x1b                  ; LC_UUID
    je .next
    cmp eax,0x32                  ; LC_BUILD_VERSION
    je .next
    cmp eax,0x24                  ; LC_VERSION_MIN_MACOSX
    je .next
    cmp eax,0xc
    je fmt_macho_linker
    cmp eax,0xe
    je fmt_macho_linker
    jmp fmt_unsupported
.thread:
    cmp ecx,184
    jne fmt_fail
    cmp dword [rbx+8],4
    jne fmt_fail
    cmp dword [rbx+12],42
    jne fmt_fail
    mov rax,[rbx+144]
    jmp .set
.main:
    cmp ecx,24
    jne fmt_fail
    mov rax,FMT_MACH_BASE
    add rax,[rbx+8]
    jc fmt_fail
.set:
    cmp qword [format_entry],0
    jne fmt_fail
    test rax,rax
    jz fmt_fail
    mov [format_entry],rax
    jmp .next
.seg:
    cmp ecx,72
    jb fmt_fail
    mov eax,[rbx+64]
    imul rax,80
    add rax,72
    cmp rax,rcx
    jne fmt_fail
    mov ecx,[rbx+64]
    lea rdi,[rbx+72]
.checksection:
    test ecx,ecx
    jz .checked
    cmp dword [rdi+60],0          ; section relocations need a linker
    jne fmt_unsupported
    mov rax,[rdi+32]
    sub rax,[rbx+24]
    jc fmt_fail
    add rax,[rdi+40]
    jc fmt_fail
    cmp rax,[rbx+32]
    ja fmt_fail
    cmp byte [rdi+64],1
    je .zero
    mov eax,[rdi+48]
    sub rax,[rbx+40]
    jc fmt_fail
    add rax,[rdi+40]
    jc fmt_fail
    cmp rax,[rbx+48]
    ja fmt_fail
.zero:
    add rdi,80
    dec ecx
    jmp .checksection
.checked:
    mov edx,[rbx+60]
    test edx,edx
    jnz .protection
    cmp qword [rbx+24],0
    jne fmt_fail
    cmp qword [rbx+48],0
    jne fmt_fail
    cmp dword [rbx+56],0
    jne fmt_fail
    jmp .next
.protection:
    mov eax,[rbx+56]
    not eax
    test edx,eax
    jnz fmt_fail
    cmp edx,1
    je .ro
    cmp edx,3
    je .rw
    cmp edx,5
    jne fmt_fail
    mov edx,1
    jmp .region
.rw:
    mov edx,2
    jmp .region
.ro:
    xor edx,edx
.region:
    mov rdi,[rbx+24]
    mov rsi,[rbx+32]
    mov rcx,[rbx+40]
    mov r8,[rbx+48]
    call fmt_segment
.next:
    mov ecx,[rbx+4]
    add rbx,rcx
    dec r15d
    jnz .loop
    cmp rbx,r14
    jne fmt_fail
    jmp fmt_ready

%include "kernel/formats_pe.asm"
%endif
format_error dd fmt_invalid
fmt_ok db 'OK',0
fmt_invalid db 'Invalid executable image',0
fmt_not_supported db 'Unsupported executable or ABI',0
fmt_no_memory db 'Cannot map executable',0
fmt_bad_import db 'Unresolved PE import',0
section .bss
alignb 8
format_segments resb FMT_MAX_SEG*FMT_STRIDE
format_base resq 1
format_entry resq 1
fmt_input resq 1
fmt_length resq 1
fmt_total resq 1
format_count resd 1
format_kind resd 1
fmt_do_map resd 1
section .text
