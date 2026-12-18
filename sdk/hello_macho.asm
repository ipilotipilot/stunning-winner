; Standalone static x86-64 Mach-O with LC_UNIXTHREAD.
BITS 64
DEFAULT REL
org 0x100000000
header:
    dd 0xfeedfacf,0x01000007,3,2
    dd 3,commands_end-commands,1,0
commands:
    dd 0x19,72
    db '__PAGEZERO'
    times 6 db 0
    dq 0,0x100000000,0,0
    dd 0,0,0,0
    dd 0x19,72
    db '__TEXT'
    times 10 db 0
    dq header,4096,0,end_image-header
    dd 5,5,0,0
    dd 5,184,4,42
    times 16 dq 0
    dq _start
    times 4 dq 0
commands_end:
_start:
    mov eax,0x2000004
    mov edi,1
    lea rsi,[message]
    mov edx,end_image-message
    syscall
    mov eax,0x2000001
    xor edi,edi
    syscall
    ud2
message db 'Darwin Mach-O write OK',10
end_image:
