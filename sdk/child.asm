%include "sdk/myos.inc"
image_start _start
_start:
    mov eax,SYS_getppid
    syscall
    test eax,eax
    jz fail
    mov rdi,rax
    mov eax,SYS_getpid
    syscall
    mov rsi,rax
    mov eax,SYS_send
    syscall
    test rax,rax
    jnz fail
    mov eax,SYS_receive
    syscall
    cmp rax,12345
    jne fail
    terminate 73
fail:
    terminate 99
section .data
image_end
