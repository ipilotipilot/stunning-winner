; System V ELF64, no MyOS-specific syscalls or runtime.
%define MYOS_OSABI 0
%include "sdk/myos.inc"
image_start _start
_start:
    mov eax,1
    mov edi,1
    lea rsi,[hello]
    mov edx,hello_end-hello
    syscall
    mov eax,60
    xor edi,edi
    syscall
    ud2
section .data
hello db 'Linux x86-64 write OK',10
hello_end:
image_end
