; Read-only ATA PIO on the legacy SECONDARY master. No access to system channel,
; no write, no reset, no DMA, no BIOS. One dispatcher/desktop owner (not IRQ-safe).
; A single fixed kernel bounce sector is used for IDENTIFY and reads.
uide_pause:
    mov dx,0x376
    in al,dx
    in al,dx
    in al,dx
    in al,dx
    ret
uide_ready:
    mov dx,0x376
    mov ecx,100000
.loop:
    in al,dx
    test al,al
    jz uide_fail
    cmp al,255
    je uide_fail
    test al,0x88
    jz uide_ok
    loop .loop
uide_fail:
    stc
    ret
uide_ok:
    clc
    ret
uide_wait:
    ; BL = expected DRQ bit. Fail boundedly on absent, ATAPI or error devices.
    mov dx,0x177
    mov ecx,100000
.loop:
    in al,dx
    test al,al
    jz uide_fail
    cmp al,255
    je uide_fail
    test al,0x80
    jnz .retry
    test al,0x21
    jnz uide_fail
    and al,8
    cmp al,bl
    je uide_ok
.retry:
    loop .loop
    jmp uide_fail
uide_transfer:
    call uide_pause
    mov bl,8
    call uide_wait
    jc .end
    mov dx,0x170
    mov edi,fx_sector
    mov ecx,256
    cld
    rep insw
    call uide_pause
    xor ebx,ebx
    jmp uide_wait
.end:
    ret
uide_identify:
    pusha
    mov dword [fx_drive_sectors],0
    mov dx,0x376
    mov al,2                        ; nIEN on this dedicated channel
    out dx,al
    mov dx,0x176
    mov al,0xa0
    out dx,al
    call uide_pause
    call uide_ready
    jc .bad
    mov dx,0x172
    xor eax,eax
    out dx,al
    inc dx
    out dx,al
    inc dx
    out dx,al
    inc dx
    out dx,al
    mov dx,0x177
    mov al,0xec
    out dx,al
    call uide_transfer
    jc .bad
    test word [fx_sector+49*2],1<<9
    jz .bad
    mov ax,[fx_sector+106*2]
    and ax,0xd000
    cmp ax,0x5000
    je .bad                         ; larger logical sectors unsupported
    mov eax,[fx_sector+60*2]         ; LBA28 capacity
    test eax,eax
    jz .bad
    mov ecx,0x10000000
    cmp eax,ecx
    cmova eax,ecx
    mov [fx_drive_sectors],eax
    popa
    clc
    ret
.bad:
    popa
    stc
    ret
; EAX=LBA -> fx_sector. Preserve every GP register. Enforce drive and BPB bounds.
uide_read:
%ifdef RT_VFS
    cmp byte [mv_fat_active],0
    jne mv_fat_sector
%endif
    pusha
    cmp eax,[fx_drive_sectors]
    jae .bad
    cmp eax,[fx_volume_sectors]
    jae .bad
    add eax,[p3_base]
    jc .bad
    cmp eax,[fx_drive_sectors]
    jae .bad
    mov ebp,eax
    shr eax,24
    and al,0xf
    or al,0xe0
    mov dx,0x176
    out dx,al
    call uide_pause
    call uide_ready
    jc .bad
    mov dx,0x172
    mov al,1
    out dx,al
    inc dx
    mov eax,ebp
    out dx,al
    inc dx
    shr eax,8
    out dx,al
    inc dx
    shr eax,8
    out dx,al
    mov dx,0x177
    mov al,0x20
    out dx,al
    call uide_transfer
    jc .bad
    popa
    clc
    ret
.bad:
    popa
    stc
    ret
