; ATA primary slave, LBA28. Only the BSP storage actor runs PIO.
; Device descriptor: sectors (qword), transfer function, flush function.
block_primary dq 2880, disk_io, ata_flush
block_user    dq 0, vol_pio, vol_flush

; RDI device, RDX first sector, ECX count, EBX buffer, AH=2 read or 3 write.
block_transfer:
    test ecx,ecx
    jz .bad
    cmp rdx,[rdi]
    jae .bad
    push rax
    mov eax,ecx
    add rax,rdx
    cmp rax,[rdi]
    pop rax
    ja .bad
    jmp [rdi+8]
.bad:
    stc
    ret

; The channel is shared with the system drive. Always restore master, even on failure.
vol_master:
    pushfq
    mov dx, ATA_BASE+6
    mov al,0xe0
    out dx,al
    call ata_delay
    popfq
    ret

vol_identify:
    pusha
    mov qword [block_user],0
    mov dx,ATA_BASE+6
    mov al,0xb0
    out dx,al
    call ata_delay
    call ata_ready
    jc .end
    mov dx,ATA_BASE+2
    xor eax,eax
    out dx,al
    inc dx
    out dx,al
    inc dx
    out dx,al
    inc dx
    out dx,al
    mov dx,ATA_STAT
    mov al,0xec
    out dx,al
    call ata_delay
    call ata_wait_data
    jc .end
    mov dx,ATA_BASE
    mov edi,vol_buf
    mov ecx,256
    rep insw
    call ata_delay
    call ata_wait_idle
    jc .end
    test word [vol_buf+98],1<<9
    jz .bad
    mov ax,[vol_buf+212]
    and ax,0xd000
    cmp ax,0x5000
    je .bad
    mov eax,[vol_buf+120]
    cmp eax,2048
    jb .bad
    cmp eax,0x10000000
    ja .bad
    mov [block_user],rax
    clc
    jmp .end
.bad:
    stc
.end:
    call vol_master
    popa
    ret

vol_flush:
    pusha
    mov dx,ATA_BASE+6
    mov al,0xf0
    out dx,al
    call ata_delay
    call ata_ready
    jc .bad
    mov dx,ATA_STAT
    mov al,0xe7
    out dx,al
    call ata_delay
    call ata_wait_idle
    jnc .end
.bad:
    call ata_recover
.end:
    call vol_master
    popa
    ret

vol_pio:
    pusha
    test ebx,ebx
    jz .invalid
    mov ebp,edx
    mov r9d,ecx
    cmp ecx,0x800000
    jae .invalid
    shl ecx,9
    dec ecx
    add ecx,ebx
    jc .invalid
    mov r8b,0x20
    cmp ah,2
    je .next
    cmp ah,3
    jne .invalid
    mov r8b,0x30
.next:
    mov dx,ATA_BASE+6
    mov eax,ebp
    shr eax,24
    or al,0xf0
    out dx,al
    call ata_delay
    call ata_ready
    jc .fail
    mov dx,ATA_BASE+2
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
    mov dx,ATA_STAT
    mov al,r8b
    out dx,al
    call ata_delay
    call ata_wait_data
    jc .fail
    mov ecx,256
    mov dx,ATA_BASE
    cmp r8b,0x30
    je .write
    mov edi,ebx
    rep insw
    jmp .done
.write:
    mov esi,ebx
    rep outsw
.done:
    call ata_delay
    call ata_wait_idle
    jc .fail
    inc ebp
    add ebx,512
    dec r9d
    jnz .next
    clc
    jmp .end
.fail:
    call ata_recover
.end:
    call vol_master
    popa
    ret
.invalid:
    popa
    stc
    ret
