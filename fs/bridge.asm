; Reuse P5's FAT parser and cluster-chain checks with a different source.
; This view never writes, and is reset before returning to the desktop.
mv_fat_sector:
    pusha
    cmp eax,[fx_volume_sectors]
    jae .fail
    mov edx,eax
    cmp rdx,[fat_sectors]
    jae .fail
    add rdx,[fat_start]
    mov edi,block_user
    mov ebx,fx_sector
    mov ecx,1
    mov ah,2
    call block_transfer
    popa
    ret
.fail:
    popa
    stc
    ret
mv_fat_probe:
    pusha
    mov eax,[fat_sectors]
    test eax,eax
    jz .bad
    mov [fx_volume_sectors],eax
    xor eax,eax
    call mv_fat_sector
    jc .bad
    call fx_mount
    popa
    ret
.bad:
    popa
    stc
    ret
mv_fat_open:
    pusha
    call mv_fat_probe
    jc .error
    mov byte [mv_fat_active],1
    mov esi,vol_name
    call fx_parse
    jc .error
    mov ebp,1
    push r12
    call fx_scan
    pop r12
    jc .error
    mov edi,[fx_size]
    cmp edi,FX_MAX_BYTES
    ja .error
    mov [r12+D_SIZE],rdi
    inc edi
    call kmalloc
    test eax,eax
    jz .error
    mov [r12+D_BUF],eax
    mov [mv_fat_dest],eax
    push r12
    call fx_readfile
    pop r12
    mov dword [mv_fat_dest],0
    jc .free
    mov byte [mv_fat_active],0
    popa
    clc
    ret
.free:
    mov edi,[r12+D_BUF]
    call kfree
.error:
    mov byte [mv_fat_active],0
    popa
    stc
    ret
