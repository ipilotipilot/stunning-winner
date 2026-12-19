%include "sdk/myos.inc"
image_start _start
_start:
    mov eax,SYS_getpid
    syscall
    mov rdi,rax
    call my_print_u64
    mov edi,200
    mov eax,SYS_sleep
    syscall
    terminate 7
%include "sdk/lib.inc"
section .data
image_end
