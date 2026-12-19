; FAT32 superfloppy, 512-byte sectors, 1..128 sectors/cluster, 1/2 FATs.
; Single owner. Scan root short names; no device writes, no execution.
%define FX_MAX_BYTES 1048576
%define FX_MAX_DIR_CLUSTERS 64
section .bss
alignb 8
fx_sector        resb 512
fx_seen          resd FX_MAX_DIR_CLUSTERS
fx_drive_sectors resd 1
fx_volume_sectors resd 1
fx_fat           resd 1
fx_data          resd 1
fx_spc           resd 1
fx_max           resd 1
fx_root          resd 1
fx_file          resd 1
fx_size          resd 1
fx_name          resb 11
section .text
%include "drivers/useride.asm"
fx_mount:                           ; validated p3_probe view, sector 0 already buffered
    cmp word [fx_sector+510],0xaa55
    jne fx_bad
    cmp word [fx_sector+11],512
    jne fx_bad
    cmp word [fx_sector+17],0        ; FAT32 does not use a fixed root
    jne fx_bad
    cmp word [fx_sector+19],0
    jne fx_bad
    cmp word [fx_sector+22],0
    jne fx_bad
    cmp word [fx_sector+42],0        ; FS version 0
    jne fx_bad
    mov eax,[fx_sector+32]
    cmp eax,[fx_volume_sectors]
    ja fx_bad
    mov [fx_volume_sectors],eax
    movzx esi,word [fx_sector+14]
    test esi,esi
    jz fx_bad
    movzx ecx,byte [fx_sector+16]
    dec ecx
    cmp ecx,1
    ja fx_bad
    inc ecx
    mov eax,[fx_sector+36]
    test eax,eax
    jz fx_bad
    cmp eax,0x10000000
    ja fx_bad
    mov r8d,eax                     ; FAT sectors per copy
    imul eax,ecx
    add eax,esi
    cmp eax,[fx_volume_sectors]
    jae fx_bad
    mov [fx_data],eax
    mov edx,[fx_volume_sectors]
    sub edx,eax
    movzx eax,word [fx_sector+40]
    test eax,0x80
    jz .fat0
    and eax,15
    cmp eax,ecx
    jae fx_bad
    imul eax,r8d
    add esi,eax
.fat0:
    mov [fx_fat],esi
    movzx ecx,byte [fx_sector+13]
    test ecx,ecx
    jz fx_bad
    lea eax,[rcx-1]
    test eax,ecx
    jnz fx_bad
    mov [fx_spc],ecx
    mov eax,edx
    xor edx,edx
    div ecx
    cmp eax,65525                   ; per FAT type determination rules
    jb fx_bad
    inc eax                         ; largest valid cluster number
    cmp eax,0x0ffffff0
    jae fx_bad
    mov [fx_max],eax
    shr eax,7                       ; largest required FAT sector index
    cmp eax,r8d
    jae fx_bad
    mov eax,[fx_sector+44]
    call fx_valid
    jc fx_bad
    mov [fx_root],eax
    clc
    ret
fx_bad:
    stc
    ret
fx_valid:
    cmp eax,2
    jb fx_bad
    cmp eax,[fx_max]
    ja fx_bad
    clc
    ret
; EAX cluster -> first data LBA. BPB checks imply every sector stays in range.
fx_lba:
    sub eax,2
    imul eax,[fx_spc]
    add eax,[fx_data]
    ret
; EAX cluster -> EAX successor (possibly EOC); CF on I/O or invalid input.
fx_next:
    call fx_valid
    jc fx_bad
    mov edx,eax
    and edx,127
    shr eax,7
    add eax,[fx_fat]
    call uide_read
    jc fx_bad
    mov eax,[abs fx_sector+rdx*4]
    and eax,0x0fffffff
    clc
    ret
; ESI -> nonempty ASCII NAME.EXT, canonicalize to 11-byte SFN; no traversal.
fx_parse:
    mov edi,fx_name
    mov ecx,11
    mov al,' '
    rep stosb
    mov edi,fx_name
    mov ecx,8
    xor edx,edx                    ; extension flag
.char:
    lodsb
    test al,al
    jz .finish
    cmp al,'.'
    jne .normal
    test edx,edx
    jnz fx_bad
    cmp edi,fx_name
    je fx_bad
    mov edx,1
    mov edi,fx_name+8
    mov ecx,3
    jmp .char
.normal:
    cmp al,'a'
    jb .upper
    cmp al,'z'
    ja .upper
    sub al,32
.upper:
    cmp al,'A'
    jb .other
    cmp al,'Z'
    jbe .store
.other:
    cmp al,'0'
    jb .punct
    cmp al,'9'
    jbe .store
.punct:
    cmp al,'_'
    je .store
    cmp al,'-'
    jne fx_bad
.store:
    test ecx,ecx
    jz fx_bad
    stosb
    dec ecx
    jmp .char
.finish:
    cmp edi,fx_name
    je fx_bad
    test edx,edx
    jz .good
    cmp edi,fx_name+8
    je fx_bad
.good:
    clc
    ret
; EBP 0 lists; EBP 1 searches for fx_name -> fx_file,fx_size.
fx_scan:
    mov r8d,[fx_root]
    xor r9d,r9d
.cluster:
    mov eax,r8d
    call fx_valid
    jc fx_bad
    cmp r9d,FX_MAX_DIR_CLUSTERS
    jae fx_bad
    xor ecx,ecx
.seen:
    cmp ecx,r9d
    je .record
    cmp [abs fx_seen+rcx*4],eax
    je fx_bad
    inc ecx
    jmp .seen
.record:
    mov [abs fx_seen+r9*4],eax
    inc r9d
    call fx_lba
    mov r10d,eax
    xor r11d,r11d
.sector:
    lea eax,[r10+r11]
    call uide_read
    jc fx_bad
    mov ebx,fx_sector
.entry:
    cmp byte [rbx],0
    je .end
    cmp byte [rbx],0xe5
    je .skip
    test byte [rbx+11],8            ; volume and long name records
    jnz .skip
    test ebp,ebp
    jz .print
    test byte [rbx+11],16
    jnz .skip
    mov esi,ebx
    mov edi,fx_name
    mov ecx,11
    repe cmpsb
    jne .skip
    movzx eax,word [rbx+20]
    and eax,0x0fff
    shl eax,16
    mov ax,[rbx+26]
    mov [fx_file],eax
    mov eax,[rbx+28]
    mov [fx_size],eax
    clc
    ret
.print:
    mov esi,ebx
    mov ecx,8
    call fx_chars
    cmp byte [rbx+8],' '
    je .suffix
    mov al,'.'
    call term_emit
    lea esi,[rbx+8]
    mov ecx,3
    call fx_chars
.suffix:
    test byte [rbx+11],16
    jz .line
    mov al,'/'
    call term_emit
.line:
    call term_newline
.skip:
    add ebx,32
    cmp ebx,fx_sector+512
    jb .entry
    inc r11d
    cmp r11d,[fx_spc]
    jb .sector
    mov eax,r8d
    call fx_next
    jc fx_bad
    cmp eax,0x0ffffff8
    jae .end
    mov r8d,eax
    jmp .cluster
.end:
    test ebp,ebp
    jnz fx_bad
    clc
    ret
fx_chars:
    lodsb
    cmp al,' '
    je .done
    cmp al,32
    jb .replace
    cmp al,126
    jbe .write
.replace:
    mov al,'?'
.write:
    call term_emit
    loop fx_chars
.done:
    ret
; Preflight exact chain length and EOC before emitting bytes. A repeated cluster
; cannot eventually reach EOC. A successful preflight thus excludes all cycles.
fx_readfile:
    mov r14d,[fx_size]
    cmp r14d,FX_MAX_BYTES
    ja fx_bad
    mov eax,[fx_file]
    test r14d,r14d
    jnz .sized
    test eax,eax
    jnz fx_bad
    clc
    ret
.sized:
    mov ecx,[fx_spc]
    shl ecx,9
    lea eax,[r14+rcx-1]
    xor edx,edx
    div ecx
    mov r9d,eax
    mov eax,[fx_file]
.check:
    call fx_next
    jc fx_bad
    dec r9d
    jnz .check
    cmp eax,0x0ffffff8
    jb fx_bad
    mov r8d,[fx_file]
.cluster:
    mov eax,r8d
    call fx_lba
    mov r10d,eax
    xor r11d,r11d
.sector:
    lea eax,[r10+r11]
    call uide_read
    jc fx_bad
    mov ecx,512
    cmp ecx,r14d
    cmova ecx,r14d
    sub r14d,ecx
    mov esi,fx_sector
%ifdef RT_VFS
    cmp dword [mv_fat_dest],0
    je .byte
    mov edi,[mv_fat_dest]
    rep movsb
    mov [mv_fat_dest],edi
    jmp .copied
%endif
.byte:
    lodsb
    call term_emit
    loop .byte
.copied:
    test r14d,r14d
    jz .done
    inc r11d
    cmp r11d,[fx_spc]
    jb .sector
    mov eax,r8d
    call fx_next
    jc fx_bad
    call fx_valid
    jc fx_bad
    mov r8d,eax
    jmp .cluster
.done:
    clc
    ret
