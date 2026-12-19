; A file larger than the entire MyFS3 data area. Intentionally use a chunk
; size not divisible by the sector size and verify a read across a boundary.
%include "sdk/myos.inc"
%define CHUNK 16377
%define BLOCKS 129
image_start _start
_start:
    lea rdi,[filename]
    mov esi,1
    mov eax,SYS_open
    syscall
    cmp rax,-13
    je denied
    cmp eax,3
    jne fail
    mov edi,eax
    xor r12d,r12d
.next:
    lea rsi,[buffer]
    mov [rsi],r12d
    mov edx,CHUNK
    mov eax,SYS_write
    syscall
    cmp eax,CHUNK
    jne fail
    inc r12d
    cmp r12d,BLOCKS
    jb .next
    mov eax,SYS_close
    syscall
    test eax,eax
    jnz fail
    lea rdi,[filename]
    xor esi,esi
    mov eax,SYS_open
    syscall
    cmp eax,3
    jne fail
    mov edi,eax
    mov rsi,-CHUNK-2
    mov edx,2
    mov eax,SYS_lseek
    syscall
    cmp rax,(BLOCKS-1)*CHUNK-2
    jne fail
    lea rsi,[buffer]
    mov edx,6
    mov eax,SYS_read
    syscall
    cmp eax,6
    jne fail
    cmp word [rsi],0x4141
    jne fail
    cmp dword [rsi+2],BLOCKS-1
    jne fail
    mov eax,SYS_close
    syscall
    test eax,eax
    jnz fail
    mov edi,CHUNK*BLOCKS
    call my_print_u64
    terminate 0
denied:
    write_stdout msg,msg_end-msg
    terminate 13
fail:
    terminate 99
%include "sdk/lib.inc"
section .data
filename db '/data/stream.bin',0
msg db 'Access denied to /data',10
msg_end:
buffer times CHUNK db 'A'
image_end
