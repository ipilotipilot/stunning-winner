bits 16
org 0x7C00
%include "include/boot.inc"
    jmp 0:start
    db 'MYOS04'
start:
    cli
    xor ax,ax
    mov ss,ax
    mov sp,0x4ff0
    mov ds,ax
    mov es,ax
    cld
    sti
    mov [drive],dl
    int 0x12
    cmp ax,384
    jb fail
    mov dl,[drive]
    mov bx,0x55aa
    mov ah,0x41
    int 0x13
    jc fail
    cmp bx,0xaa55
    jne fail
    test cx,1
    jz fail
    mov si,dap
    mov dl,[drive]
    mov ah,0x42
    int 0x13
    jc fail
    mov si,STAGE_ADDR
    mov cx,STAGE_SECTORS*256
    xor bx,bx
.sum:
    lodsw
    add bx,ax
    loop .sum
    cmp bx,STAGE_SUM
    jne fail
    mov dl,[drive]
    jmp 0:STAGE_ADDR
fail:
    mov si,message
.show:
    lodsb
    test al,al
    jz .stop
    mov ah,0xe
    mov bx,7
    int 0x10
    jmp .show
.stop:
    cli
    hlt
    jmp .stop
drive db 0
message db 'MyOS: invalid boot stage, IDE or RAM',0
align 4
dap db 16,0
    dw STAGE_SECTORS,STAGE_ADDR,0
    dq 1
times 510-($-$$) db 0
dw 0xaa55
