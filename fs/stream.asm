; A single pending copy-on-write transaction per MyVolume. Existing
; descriptors keep their extents, and readers of the pending file wait
; until it is published. Uncommitted data is unreachable after reset.
; R12=descriptor, RDX=desired final length. Grow without overwriting a
; committed file or the previous (unpublished) staging extent.
mv_reserve:
    pusha
    test rdx,rdx
    jz .ok
    mov rcx,rdx
    add rcx,511
    jc .bad
    shr rcx,9
    cmp rcx,[r12+D_ALLOC]
    jbe .ok
    mov rdx,[r12+D_BASE]
    call vol_extent
    jc .bad
    mov [r12+D_ALLOC],rcx
    mov r14,rdx
    cmp rdx,[r12+D_BASE]
    je .ok
    mov r15,[r12+D_SIZE]
    add r15,511
    shr r15,9
    xor r13d,r13d
.copy:
    cmp r13,r15
    jae .set
    mov rdx,[r12+D_BASE]
    add rdx,r13
    mov ebx,vol_scratch
    mov ecx,1
    mov ah,2
    call vol_io
    jc .bad
    lea rdx,[r14+r13]
    mov ah,3
    call vol_io
    jc .bad
    inc r13
    jmp .copy
.set:
    mov [r12+D_BASE],r14
.ok:
    popa
    clc
    ret
.bad:
    popa
    stc
    ret

; Initialize a pending append by verifying/copying the original data.
mv_append_copy:
    pusha
    mov rbp,rbx
    mov rdx,[rbp+VR_SIZE]
    call mv_reserve
    jc .bad
    mov r15,rdx
    xor r13d,r13d
    xor r14d,r14d
.loop:
    test r15,r15
    jz .check
    mov rdx,[rbp+VR_BASE]
    add rdx,r13
    mov ebx,vol_scratch
    mov ecx,1
    mov ah,2
    call vol_io
    jc .bad
    mov rdx,[r12+D_BASE]
    add rdx,r13
    mov ah,3
    call vol_io
    jc .bad
    mov ecx,512
    cmp rcx,r15
    cmova rcx,r15
    sub r15,rcx
    mov esi,vol_scratch
    mov eax,r14d
    call vol_crc
    mov r14d,eax
    inc r13
    jmp .loop
.check:
    cmp r14d,[rbp+VR_CRC]
    jne .bad
    mov [r12+D_CRC],r14d
    mov rax,[rbp+VR_SIZE]
    mov [r12+D_SIZE],rax
    mov [r12+D_POS],rax
    popa
    clc
    ret
.bad:
    popa
    stc
    ret

; EAX handle, ESI source, ECX count. Sequential append to a new extent.
; After any failed write the entire transaction is invalid, even on close.
vfs_write:
    mv_enter
    call mv_get
    jc mv_badfd
    cmp [mv_writer],r12d
    jne mv_badfd
    cmp dword [r12+D_BAD],0
    jne mv_io
    mov r13d,ecx
    test r13d,r13d
    jz mv_ok
    mov r14,[r12+D_SIZE]
    mov rdx,r14
    add rdx,r13
    jc .full
    call mv_reserve
    jc .full
    mov ebp,r13d
    mov eax,[r12+D_CRC]
    push rsi
    call vol_crc
    pop rsi
    mov [r12+D_CRC],eax
.next:
    mov rdx,r14
    shr rdx,9
    add rdx,[r12+D_BASE]
    mov r15d,r14d
    and r15d,511
    jnz .resume
    cmp ebp,512
    jb .last
    mov ecx,ebp
    shr ecx,9
    cmp ecx,128
    jbe .direct
    mov ecx,128
.direct:
    mov ebx,esi
    mov ah,3
    call vol_io
    jc .io
    shl ecx,9
    add rsi,rcx
    mov eax,ecx
    jmp .advance
.last:
    mov edi,vol_scratch
    xor eax,eax
    mov ecx,64
    rep stosq
    jmp .part
.resume:
    mov ebx,vol_scratch
    mov ah,2
    mov ecx,1
    call vol_io
    jc .io
.part:
    lea edi,[r15+vol_scratch]
    mov ecx,512
    sub ecx,r15d
    cmp ecx,ebp
    cmova ecx,ebp
    mov r15d,ecx
    rep movsb
    mov ebx,vol_scratch
    mov ecx,1
    mov ah,3
    call vol_io
    jc .io
    mov eax,r15d
.advance:
    add r14,rax
    sub ebp,eax
    jnz .next
    mov [r12+D_SIZE],r14
    mov [r12+D_POS],r14
    mov rax,r13
    jmp mv_value
.io:
    mov dword [r12+D_BAD],1
    jmp mv_io
.full:
    mov dword [r12+D_BAD],1
    jmp mv_full

vfs_abort:
    mv_enter
    call mv_get
    jc mv_badfd
    xor r14d,r14d
    jmp vfs_close.drop
vfs_close:
    mv_enter
    call mv_get
    jc mv_badfd
    xor r14d,r14d
    cmp dword [r12+D_MODE],0
    je .drop
    cmp dword [r12+D_BAD],0
    jne .failed
    xor eax,eax
    mov edi,vol_pending
    mov ecx,16
    rep stosq
    mov eax,[r12+D_KIND]
    mov [vol_pending+VR_KIND],eax
    mov rax,[r12+D_BASE]
    mov [vol_pending+VR_BASE],rax
    mov rax,[r12+D_SIZE]
    mov [vol_pending+VR_SIZE],rax
    mov eax,[r12+D_CRC]
    mov [vol_pending+VR_CRC],eax
    mov esi,vol_name2
    mov edi,vol_pending+VR_NAME
    mov ecx,6
    rep movsq
    push r12
    mov r12d,[r12+D_REC]
    call vol_commit
    pop r12
    jnc .drop
.failed:
    inc r14d
.drop:
    cmp r12d,[mv_writer]
    jne .buffer
    mov dword [mv_writer],0
.buffer:
    mov edi,[r12+D_BUF]
    test edi,edi
    jz .clear
    call kfree
.clear:
    mov rdi,r12
    xor eax,eax
    mov ecx,8
    rep stosq
    test r14d,r14d
    jnz mv_io
    jmp mv_ok

; Kernel-only convenience entry for editor, shell and extraction. ESI=path,
; EDI=bytes, ECX=count. Commit only after the complete buffer reached disk.
vfs_replace:
    mov edx,1
vfs_store:
    push rbx
    call vfs_open
    jc .end
    mov ebx,eax
    push rsi
    mov esi,edi
    call vfs_write
    pop rsi
    mov eax,ebx
    jc .abort
    call vfs_close
    jmp .end
.abort:
    call vfs_abort
    stc
.end:
    pop rbx
    ret
