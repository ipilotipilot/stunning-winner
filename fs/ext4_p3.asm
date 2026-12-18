; MyOS Preview 3. Read-only ext4 extent-leaf subset. All disk offsets are
; volume-relative and checked on the actual device in uide_read.
section .bss
alignb 8
e3_blocks resd 1
e3_inodes resd 1
e3_ipg resd 1
e3_isize resd 1
e3_bs resd 1
e3_spb resd 1
e3_gdt resd 1
e3_mode resd 1
e3_ino resd 1
e3_uid resd 1
e3_gid resd 1
e3_perm resd 1
e3_path resd 1
e3_token resd 1
e3_len resd 1
e3_ext resb 60
alignb 8
e3_data resb 4096
section .text
e3_mount:
    mov eax,2                        ; superblock at byte 1024
    call uide_read
    jc fx_bad
    cmp word [fx_sector+56],0xef53
    jne fx_bad
    cmp word [fx_sector+58],1        ; clean; never replay a journal
    jne fx_bad
    cmp dword [fx_sector+72],0       ; Linux inode OS-dependent field layout
    jne fx_bad
    cmp dword [fx_sector+76],1
    jne fx_bad
    cmp dword [fx_sector+96],0x42    ; exactly extents and typed dirents
    jne fx_bad
    cmp dword [fx_sector+92],0
    jne fx_bad
    test dword [fx_sector+100],~3   ; sparse_super, large_file permitted
    jnz fx_bad
    mov ecx,[fx_sector+24]
    cmp ecx,2
    ja fx_bad
    mov eax,1024
    shl eax,cl
    mov [e3_bs],eax
    shr eax,9
    mov [e3_spb],eax
    mov eax,[fx_sector+4]
    test eax,eax
    jz fx_bad
    mov [e3_blocks],eax
    mul dword [e3_spb]
    test edx,edx
    jnz fx_bad
    cmp eax,[fx_volume_sectors]
    ja fx_bad
    mov eax,[fx_sector+20]
    xor edx,edx
    cmp dword [e3_bs],1024
    sete dl
    cmp eax,edx
    jne fx_bad
    inc eax
    mov [e3_gdt],eax
    mov eax,[fx_sector+0]
    cmp eax,2
    jb fx_bad
    mov [e3_inodes],eax
    mov eax,[fx_sector+40]
    test eax,eax
    jz fx_bad
    mov [e3_ipg],eax
    movzx eax,word [fx_sector+88]
    cmp eax,128
    je .isize
    cmp eax,256
    jne fx_bad
.isize:
    mov [e3_isize],eax
    clc
    ret
; EAX physical block -> e3_data. Preserve GP incl EAX, return CF.
e3_block:
    pusha
    test eax,eax
    jz .bad
    cmp eax,[e3_blocks]
    jae .bad
    imul eax,[e3_spb]
    mov ebx,eax
    mov ebp,[e3_spb]
    mov edi,e3_data
.loop:
    mov eax,ebx
    call uide_read
    jc .bad
    mov esi,fx_sector
    mov ecx,128
    rep movsd
    inc ebx
    dec ebp
    jnz .loop
    popa
    clc
    ret
.bad:
    popa
    stc
    ret
; Load inode, keep bounded size + extent data separate from block cache.
e3_inode:
    mov [e3_ino],eax
    test eax,eax
    jz fx_bad
    cmp eax,[e3_inodes]
    ja fx_bad
    dec eax
    xor edx,edx
    div dword [e3_ipg]              ; eax=group, edx=index
    mov r8d,edx
    mov edx,32
    mul edx
    test edx,edx
    jnz fx_bad
    xor edx,edx
    div dword [e3_bs]
    add eax,[e3_gdt]
    jc fx_bad
    call e3_block
    jc fx_bad
    mov r9d,[abs e3_data+rdx+8]     ; bg_inode_table_lo
    test r9d,r9d
    jz fx_bad
    mov eax,r8d
    mul dword [e3_isize]
    test edx,edx
    jnz fx_bad
    div dword [e3_bs]
    add eax,r9d
    jc fx_bad
    call e3_block
    jc fx_bad
    lea ebx,[abs e3_data+rdx]
    cmp dword [rbx+108],0
    jne fx_bad
    mov eax,[rbx+4]
    cmp eax,1048576
    ja fx_bad
    mov [fx_size],eax
    movzx eax,word [rbx+120]
    shl eax,16
    mov ax,[rbx+2]
    mov [e3_uid],eax
    movzx eax,word [rbx+122]
    shl eax,16
    mov ax,[rbx+24]
    mov [e3_gid],eax
    movzx eax,word [rbx]
    mov ecx,eax
    and ecx,0xfff
    mov [e3_perm],ecx
    and eax,0xf000
    cmp eax,0x4000
    je .mode
    cmp eax,0x8000
    jne fx_bad
.mode:
    mov [e3_mode],eax
    cmp dword [rbx+32],0x80000      ; no encryption, inline, index, etc.
    jne fx_bad
    lea esi,[rbx+40]
    mov edi,e3_ext
    mov ecx,15
    rep movsd
    cmp word [e3_ext],0xf30a
    jne fx_bad
    cmp word [e3_ext+6],0
    jne fx_bad
    cmp word [e3_ext+4],4
    jne fx_bad
    cmp word [e3_ext+2],4
    ja fx_bad
    clc
    ret
; EAX logical block index -> e3_data. Reject sparse/unwritten and bad extents.
e3_logical:
    pusha
    mov ebp,eax
    movzx ecx,word [e3_ext+2]
    mov esi,e3_ext+12
.loop:
    test ecx,ecx
    jz .bad
    mov edx,ebp
    sub edx,[rsi]
    jc .bad
    movzx eax,word [rsi+4]
    test eax,eax
    jz .bad
    cmp eax,32768
    ja .bad
    cmp edx,eax
    jb .hit
    add esi,12
    dec ecx
    jmp .loop
.hit:
    cmp word [rsi+6],0
    jne .bad
    add eax,[rsi+8]
    jc .bad
    cmp eax,[e3_blocks]
    ja .bad
    mov eax,[rsi+8]
    test eax,eax
    jz .bad
    add eax,edx
    call e3_block
    jc .bad
    popa
    clc
    ret
.bad:
    popa
    stc
    ret
; e3_token/e3_len: if len=0 list, else return matching inode number in EAX.
e3_dirscan:
    cmp dword [e3_mode],0x4000
    jne fx_bad
    mov eax,[fx_size]
    xor edx,edx
    div dword [e3_bs]
    test edx,edx
    jnz fx_bad
    test eax,eax
    jz fx_bad
    mov r14d,eax
    xor r12d,r12d
.nextblock:
    mov eax,r12d
    call e3_logical
    jc fx_bad
    mov ebx,e3_data
    mov r13d,[e3_bs]
    add r13d,ebx
.entry:
    lea eax,[rbx+8]
    cmp eax,r13d
    ja fx_bad
    movzx ebp,word [rbx+4]
    cmp ebp,8
    jb fx_bad
    test ebp,3
    jnz fx_bad
    lea eax,[rbx+rbp]
    cmp eax,r13d
    ja fx_bad
    movzx ecx,byte [rbx+6]
    lea eax,[rcx+8]
    cmp eax,ebp
    ja fx_bad
    cmp dword [rbx],0
    je .skip
    test ecx,ecx
    jz fx_bad
    lea esi,[rbx+8]
    cmp dword [e3_len],0
    je .print
    cmp ecx,[e3_len]
    jne .skip
    mov edi,[e3_token]
    repe cmpsb
    jne .skip
    mov eax,[rbx]
    clc
    ret
.print:
    cmp byte [rsi],'.'
    jne .chars
    cmp ecx,1
    je .skip
    cmp ecx,2
    jne .chars
    cmp byte [rsi+1],'.'
    je .skip
.chars:
    lodsb
    cmp al,32
    jb .replace
    cmp al,127
    jne .emit
.replace:
    mov al,'?'
.emit:
    call term_emit
    loop .chars
    cmp byte [rbx+7],2
    jne .nl
    mov al,'/'
    call term_emit
.nl:
    call term_newline
.skip:
    add ebx,ebp
    cmp ebx,r13d
    jb .entry
    inc r12d
    cmp r12d,r14d
    jb .nextblock
    cmp dword [e3_len],0
    jne fx_bad
    clc
    ret
; Bounded path components; no dot traversal, links, or empty intermediate names.
e3_walk:
    mov [e3_path],esi
    mov eax,2
.again:
    call e3_inode
    jc fx_bad
    mov esi,[e3_path]
    cmp byte [rsi],0
    je .done
    mov [e3_token],esi
    xor ecx,ecx
.token:
    mov al,[rsi+rcx]
    test al,al
    jz .end
    cmp al,'/'
    je .slash
    cmp al,32
    jb fx_bad
    inc ecx
    cmp ecx,255
    ja fx_bad
    jmp .token
.slash:
    lea eax,[rsi+rcx+1]
    jmp .found
.end:
    lea eax,[rsi+rcx]
.found:
    test ecx,ecx
    jz fx_bad
    cmp byte [rsi],'.'
    jne .ok
    cmp ecx,1
    je fx_bad
    cmp ecx,2
    jne .ok
    cmp byte [rsi+1],'.'
    je fx_bad
.ok:
    mov [e3_path],eax
    mov [e3_len],ecx
    call e3_dirscan
    jnc .again
    stc
    ret
.done:
    clc
    ret
e3_list:
    call e3_walk
    jc e3_termfail
    mov dword [e3_len],0
    call e3_dirscan
    jc e3_termfail
    ret
e3_open_file:
    call e3_walk
    jc e3_fail
    cmp dword [e3_mode],0x8000
    jne e3_fail
    clc
    ret
e3_cat:
    xor r12d,r12d
    mov r13d,[fx_size]
.loop:
    test r13d,r13d
    jz .end
    mov eax,r12d
    call e3_logical
    jc e3_fail
    mov ecx,[e3_bs]
    cmp ecx,r13d
    cmova ecx,r13d
    sub r13d,ecx
    mov esi,e3_data
.byte:
    lodsb
    call term_emit
    loop .byte
    inc r12d
    jmp .loop
.end:
    clc
    ret
e3_termfail:
    call e3_fail
    jmp term_error
e3_fail:
    mov esi,e3_msg
    stc
    ret
e3_msg db 'ext4: unavailable path or unsupported inode/extent.',0
