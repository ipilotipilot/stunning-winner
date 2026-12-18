; This program runs ten times in distinct private roots. The process on
; slot 0 maps a VA that must be inaccessible to all its siblings.
%include "sdk/myos.inc"
image_start _start
_start:
    mov eax,SYS_getpid
    syscall
    sub eax,3
    shr eax,1
    test eax,eax
    jz owner
    cmp eax,1
    je other
    cmp eax,2
    je kernel
    cmp eax,3
    je privilege
    cmp eax,4
    je invalid
    cmp eax,5
    je nx
    cmp eax,6
    je readonly
    cmp eax,7
    je bad_stack
    cmp eax,8
    je io
    mov eax,SYS_getpid
    int 0x80
    cmp eax,21
    jne error
    terminate 42
owner:
    mov eax,SYS_mmap
    xor edi,edi
    mov esi,4096
    mov edx,3
    mov r10d,0x22
    xor r9d,r9d
    syscall
    cmp rax,0x10000000
    jne error
    mov dword [rax],0x12345678
    mov edi,5
    mov eax,SYS_sleep
    syscall
    cmp dword [abs 0x10000000],0x12345678
    jne error
    terminate 41
other:
    mov edi,2
    mov eax,SYS_sleep
    syscall
    mov eax,[abs 0x10000000]
    jmp error
kernel:
    mov dword [abs 0x100000],0
    jmp error
privilege:
    cli
    jmp error
invalid:
    ud2
nx:
    jmp data_byte
readonly:
    mov byte [_start],0
    jmp error
bad_stack:
    mov rsp,0x800000000000
    mov eax,SYS_yield
    syscall
    jmp error
io:
    in al,0x60
error:
    terminate 99
section .data
data_byte db 0xc3
image_end
