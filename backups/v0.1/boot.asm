; Сборка из каталога проекта: nasm -f bin boot.asm -o os.img
bits 16
org 0x7C00

    jmp 0x0000:start

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    cld
    sti
    mov [boot_drive], dl       ; BIOS передаёт номер диска в DL.

read_kernel:
    mov ah, 0x02               ; Чтение секторов через BIOS.
    mov al, kernel_sectors
    mov bx, kernel             ; Загрузить ядро сразу за загрузчиком.
    mov cx, 2                  ; Цилиндр 0, сектор 2 (нумерация с 1).
    xor dh, dh                 ; Головка 0.
    mov dl, [boot_drive]
    int 0x13
    jnc kernel

    dec byte [attempts]
    jz disk_error
    xor ah, ah                 ; Сброс диска перед повторным чтением.
    mov dl, [boot_drive]
    int 0x13
    jmp read_kernel

disk_error:
    mov si, error_message
.print:
    lodsb
    test al, al
    jz .halt
    mov ah, 0x0E
    mov bx, 7
    int 0x10
    jmp .print
.halt:
    cli
    hlt
    jmp .halt

boot_drive    db 0
attempts      db 3
error_message db 'Cannot read kernel.', 0

times 510 - ($ - $$) db 0
dw 0xAA55

kernel:
%include "kernel.asm"
kernel_sectors equ ($ - kernel + 511) / 512
%if ($ - kernel) > 17 * 512
    %error "Kernel exceeds the remaining 17 sectors of the first track"
%endif

; Стандартная дискета 1,44 МБ (80 цилиндров, 2 головки, 18 секторов).
times 1474560 - ($ - $$) db 0
