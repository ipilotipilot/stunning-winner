%include "sdk/myos.inc"
image_start _start
_start:
    lea rdi,[message]
    call my_puts
    xor edi,edi
    jmp my_exit

%include "sdk/lib.inc"
section .data
message db 'Hello from MyOS ELF64!',10,0
image_end
