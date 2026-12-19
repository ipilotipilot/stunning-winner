%include "sdk/myos.inc"
image_start _start
_start:
    lea rdi,[path]
    mov eax,SYS_spawn
    syscall
    test eax,eax
    jle fail
    mov r12,rax
    mov eax,SYS_receive
    syscall
    cmp rax,r12
    jne fail
    mov rdi,r12
    mov esi,12345
    mov eax,SYS_send
    syscall
    test rax,rax
    jnz fail
    mov rdi,r12
    mov eax,SYS_wait
    syscall
    cmp rax,73
    jne fail
    mov rdi,r12
    mov eax,SYS_wait
    syscall
    test rax,rax
    jns fail
    mov rdi,r12
    call my_print_u64
    write_stdout msg,end_msg-msg
    terminate 0
fail:
    terminate 99
%include "sdk/lib.inc"
section .data
path db '/bin/child.elf',0
msg db 'Child replied and exited',10
end_msg:
image_end
