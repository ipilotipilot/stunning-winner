; Write to a pending replacement then exit with an error before close.
%include "sdk/myos.inc"
image_start _start
_start:
    lea rdi,[path]
    mov esi,1
    mov eax,SYS_open
    syscall
    cmp eax,3
    jne fail
    mov edi,eax
    lea rsi,[text]
    mov edx,4
    mov eax,SYS_write
    syscall
    cmp eax,4
    jne fail
    ud2
fail:
    terminate 99
section .data
path db '/data/safe',0
text db 'lost'
image_end
