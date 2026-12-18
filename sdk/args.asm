%include "sdk/myos.inc"
image_start _start
_start:
    mov r12,[rsp]
    lea r13,[rsp+8]
.next:
    test r12,r12
    jz .done
    mov rdi,[r13]
    call my_puts
    write_stdout line_feed,1
    add r13,8
    dec r12
    jmp .next
.done:
    terminate 0
%include "sdk/lib.inc"
section .data
line_feed db 10
image_end
