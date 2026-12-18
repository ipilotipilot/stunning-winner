bits 64
section .text
_start:
    mov rax, 1
    mov rdi, 1
    mov rsi, greeting
    mov rdx, length
    syscall
    mov rax, 60
    xor rdi, rdi
    syscall
section .data
greeting db 'Assembly Studio', 10
length equ 16
