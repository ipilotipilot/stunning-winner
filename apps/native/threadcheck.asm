; A standalone, freestanding native ELF64 file. No kernel symbols are linked.
; nasm -f bin apps/native/threadcheck.asm -o apps/native/threadcheck.elf
bits 64
org 0x8000000000
eh:
    db 0x7f,'ELF',2,1,1,255,0,0,0,0,0,0,0,0
    dw 2,62
    dd 1
    dq main,ph-eh,0
    dd 0x4d590001               ; MyOS native ABI v1
    dw 64,56,1,0,0,0
ph: dd 1,5                       ; one read/execute segment
    dq 0,eh,0,program_end-eh,program_end-eh,4096
main:
    mov ax,cs
    and eax,3
    cmp eax,3
    jne .failure
    xor eax,eax                  ; abi_version()
    int 0x80
    cmp eax,65536
    jne .failure
    mov eax,1                   ; gettid()
    int 0x80
    mov r12,rax
    push r12                    ; two processes use this same virtual address
    mov eax,0xdead              ; unknown number: ENOSYS
    int 0x80
    cmp rax,-38
    jne .failure
    mov eax,4                   ; ticks()
    int 0x80
    mov r13,rax
.again:
    mov eax,3                   ; yield()
    int 0x80
    cmp [rsp],r12
    jne .failure
    mov eax,4
    int 0x80
    sub rax,r13
    cmp rax,14
    jb .again
    mov edi,42
    jmp .exit
.failure:
    mov edi,99
.exit:
    mov eax,2                   ; exit(status)
    int 0x80
    ud2
program_end:
