; ATA PIO, primary master IDE, 512-byte logical sectors, LBA28.
; Synchronous transfers in Long Mode. No BIOS, DMA or disk interrupt handler.
; The boot sector is read only during identification. All data I/O is
; constrained to the MyFS3 range. Never address a secondary or slave device.
%define ATA_BASE   0x1F0
%define ATA_STAT   0x1F7
%define ATA_CTRL   0x3F6
; FLUSH CACHE can remain BSY for longer than 100,000 emulated INs. A
; fixed poll count varies widely with host CPU speed. Use the PIT for the
; normal deadline, plus a bounded fallback when interrupts are masked.
%define ATA_LIMIT  10000000
%macro ata_deadline 0
    push r10
    mov r10,[ticks]
    add r10,3*TIMER_HZ
    mov ecx,ATA_LIMIT
%endmacro
%macro ata_retry 0
    dec ecx
    jz .absent
    test cl,cl
    jnz .poll
    pause
    cmp [ticks],r10
    jb .poll
%endmacro

; Four reads of alternate status after drive selection / command / data.
ata_delay:
    mov dx, ATA_CTRL
    in al, dx
    in al, dx
    in al, dx
    in al, dx
    ret

; A failed PIO command can leave the task file in the aborted state. Reset
; the primary channel in polling mode and wait before subsequent reads. Do
; not retry the failed write or report it as committed to the filesystem.
ata_recover:
    mov dx, ATA_CTRL
    mov al, 6                       ; nIEN | SRST
    out dx, al
    mov ecx, 32
.hold:
    call ata_delay
    loop .hold
    mov al, 2                       ; retain nIEN
    out dx, al
    call ata_delay
    call ata_ready
    stc
    ret

; A failed write may leave ERR set until the next command. Wait only for
; BSY/DRQ to clear before touching the task file. Never issue a new command
; during a timed-out transfer that still expects data.
ata_ready:
    ata_deadline
    mov dx, ATA_CTRL
.poll:
    in al, dx
    test al, al
    jz .absent
    cmp al, 0xFF
    je .absent
    test al, 0x88
    jz .ok
    ata_retry
.absent:
    stc
.ok:
    pop r10
    ret

; Poll until the device is no longer busy, with DRQ in the requested state.
; ERR and DF terminate a command even if DRQ happens to be set.
ata_wait_data:
    mov ah, 8
    jmp ata_wait
ata_wait_idle:
    xor ah, ah
ata_wait:
    push rcx
    ata_deadline
    mov dx, ATA_STAT
.poll:
    in al, dx
    mov [ata_status], al
    test al, al
    jz .absent
    cmp al, 0xFF
    je .absent
    test al, 0x80
    jnz .retry
    test al, 0x21
    jnz .error
    and al, 8
    cmp al, ah
    je .done
.retry:
    ata_retry
    jmp .absent
.error:
    mov dx, ATA_BASE + 1
    in al, dx
    mov [ata_error], al
.absent:
    stc
.done:
    pop r10
    pop rcx
    ret

; EBP = LBA (0..2879), EBX = buffer, R8B = ATA command.
ata_one:
    mov dx, ATA_BASE + 6
    mov al, 0xE0
    out dx, al
    call ata_delay
    call ata_ready
    jc .end
    mov dx, ATA_BASE + 2
    mov al, 1
    out dx, al
    inc dx
    mov eax, ebp
    out dx, al
    inc dx
    shr eax, 8
    out dx, al
    inc dx
    xor al, al
    out dx, al
    mov dx, ATA_STAT
    mov al, r8b
    out dx, al
    call ata_delay
    call ata_wait_data
    jc .end
    mov dx, ATA_BASE
    mov ecx, 256
    cmp r8b, 0x30
    je .write
    mov edi, ebx
    rep insw
    jmp .finish
.write:
    mov esi, ebx
    rep outsw
.finish:
    call ata_delay
    jmp ata_wait_idle
.end:
    ret

; Verify the actual drive, LBA support, sector size and MyOS signature before
; permitting writes. The filesystem layer also validates both metadata copies.
ata_init:
    pusha
    mov byte [ata_present], 0
    mov byte [ata_error], 0
    mov dword [ata_sectors], 0
    cmp byte [abs BI_DRIVE], 0x80    ; only the first BIOS hard disk
    jne .bad
    mov dx, ATA_CTRL
    mov al, 2                       ; nIEN, this driver polls.
    out dx, al
    mov dx, ATA_BASE + 6
    mov al, 0xA0
    out dx, al
    call ata_delay
    call ata_ready
    jc .bad
    mov dx, ATA_BASE + 2
    xor al, al
    out dx, al
    inc dx
    out dx, al
    inc dx
    out dx, al
    inc dx
    out dx, al
    mov dx, ATA_STAT
    mov al, 0xEC                    ; IDENTIFY DEVICE
    out dx, al
    call ata_delay
    call ata_wait_data
    jc .bad
    mov dx, ATA_BASE
    lea rdi, [ata_identify]
    mov ecx, 256
    rep insw
    call ata_delay
    call ata_wait_idle
    jc .bad
    test word [ata_identify + 49*2], 1 << 9
    jz .bad
    mov ax, [ata_identify + 106*2]
    and ax, 0xD000
    cmp ax, 0x5000                  ; valid word 106, sector >256 words
    je .bad
    mov eax, [ata_identify + 60*2]
    cmp eax, 4096                    ; complete 2 MiB system image
    jb .bad
    mov [ata_sectors], eax
    xor ebp, ebp
    lea rbx, [ata_identify]
    mov r8b, 0x20
    call ata_one
    jc .bad
    cmp dword [ata_identify + 5], 'MYOS'
    jne .bad
    cmp word [ata_identify + 9], '04'
    jne .bad
    cmp word [ata_identify + 510], 0xAA55
    jne .bad
    mov byte [ata_present], 1
    popa
    clc
    ret
.bad:
    popa
    stc
    ret

; AH = 2/3 (read/write), EDX = initial LBA, ECX = sectors, EBX = buffer.
; CF reports failure, all GPRs preserved, DF=0 required.
disk_io:
    pusha
    cmp byte [ata_present], 1
    jne .invalid
    cmp edx, 160
    jb .invalid
    cmp edx, 2880
    jae .invalid
    test ecx, ecx
    jz .invalid
    mov ebp, edx
    mov edx, 2880
    sub edx, ebp
    cmp ecx, edx
    ja .invalid
    ; Reject a null buffer or one crossing the low-4-GiB ABI boundary.
    test ebx, ebx
    jz .invalid
    mov edx, ecx
    shl edx, 9
    dec edx
    add edx, ebx
    jc .invalid
    mov r9d, ecx
    mov r8b, 0x20
    cmp ah, 2
    je .next
    cmp ah, 3
    jne .invalid
    mov r8b, 0x30
.next:
    call ata_one
    jc .recover
    add ebx, 512
    inc ebp
    dec r9d
    jnz .next
    popa
    clc
    ret
.recover:
    call ata_recover
.invalid:
    popa
    stc
    ret

; Order all preceding data and table writes before publishing a new header.
; A second barrier after the header confirms completion to the caller.
ata_flush:
    pusha
    cmp byte [ata_present], 1
    jb .done
    call ata_ready
    jc .done
    mov dx, ATA_STAT
    mov al, 0xE7                    ; FLUSH CACHE
    out dx, al
    call ata_delay
    call ata_wait_idle
    jnc .done
    call ata_recover
.done:
    popa
    ret

ata_present db 0
ata_status  db 0
ata_error   db 0
ata_sectors dd 0
section .bss
alignb 16
ata_identify resb 512
section .text
