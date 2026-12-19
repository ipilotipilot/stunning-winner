; MyVolume, MyFS3 and FAT32 descriptors. Only BSP services use this API.
; Handles are indices starting at one. Kernel pointers never cross the ABI.
; AH=2/3 block transfers are confined to the selected, validated partition.
%define D_KIND 0
%define D_REC 4
%define D_POS 8
%define D_SIZE 16
%define D_MODE 24
%define D_GEN 28
%define D_BASE 32
%define D_ALLOC 40
%define D_CRC 48
%define D_BUF 52
%define D_BAD 56
%define D_OWNER 60
%define D_BYTES 64
%define D_MAX 64
%macro mv_enter 0
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    push rsi
    push rdi
    push rcx
    push rdx
%endmacro
mv_badfd:
    mov eax,mv_err_fd
    jmp mv_fail
mv_busy:
    mov eax,mv_err_busy
    jmp mv_fail
mv_missing:
    mov eax,mv_err_missing
    jmp mv_fail
mv_invalid:
    mov eax,mv_err_path
    jmp mv_fail
mv_io:
    mov eax,mv_err_io
    jmp mv_fail
mv_corrupt:
    mov eax,mv_err_crc
    jmp mv_fail
mv_nomem:
    mov eax,mv_err_mem
    jmp mv_fail
mv_ro:
    mov eax,mv_err_ro
    jmp mv_fail
mv_full:
    mov eax,mv_err_full
mv_fail:
    mov [mv_error],eax
    xor eax,eax
    stc
    jmp mv_end
mv_ok:
    xor eax,eax
mv_value:
    clc
mv_end:
    pop rdx
    pop rcx
    pop rdi
    pop rsi
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
mv_error dd mv_err_missing
mv_err_fd db 'Invalid descriptor',0
mv_err_busy db 'Volume or file is busy',0
mv_err_missing db 'File or volume not found',0
mv_err_path db 'Invalid path, size or offset',0
mv_err_io db 'Disk transfer failed',0
mv_err_crc db 'Invalid volume or file checksum',0
mv_err_mem db 'Not enough memory',0
mv_err_ro db 'Read-only namespace',0
mv_err_full db 'No free directory slot or contiguous extent',0
vol_ready db 'MyVolume mounted',0
vol_invalid db 'Additional disk has no supported partition map',0
vol_absent db 'MyVolume disk absent',0
fat_ready db 'FAT32 mounted read-only',0
mv_kind_names dd 0,mv_bin,mv_data,mv_apps,mv_pkgs,mv_fat,mv_sys
mv_bin db '/bin',0
mv_data db '/data',0
mv_apps db '/apps',0
mv_pkgs db '/packages',0
mv_fat db '/fat',0
mv_sys db '/',0
mv_writer dd 0
mv_fat_active db 0
mv_fat_dest dd 0
section .bss
alignb 16
mv_handles resb D_BYTES*D_MAX
section .text
%include "drivers/volume.asm"
%include "fs/volume.asm"

; ESI kernel path -> EAX 1..5 and zero-padded vol_name or 6 MyFS3.
; An empty leaf denotes the namespace root, accepted for listings only.
mv_path:
    push rsi
    push rdi
    push rdx
    push rcx
    push r8
    mov r8,rsi
    mov edx,1
.try:
    mov rsi,r8
    mov edi,[mv_kind_names+rdx*4]
.match:
    cmp byte [rdi],0
    je .boundary
    cmpsb
    je .match
.next:
    inc edx
    cmp edx,6
    jb .try
    jmp .ok
.boundary:
    mov al,[rsi]
    test al,al
    jz .leaf
    cmp al,'/'
    jne .next
    inc rsi
.leaf:
    mov edi,vol_name
    xor eax,eax
    mov ecx,6
    rep stosq
    cmp byte [rsi],0
    je .ok
    mov edi,vol_name
    mov ecx,48
.copy:
    lodsb
    stosb
    test al,al
    jz .check
    loop .copy
    jmp .bad
.check:
    mov esi,vol_name
    call fs_validate_name
    jc .bad
.ok:
    mov eax,edx
    clc
    jmp .out
.bad:
    xor eax,eax
    stc
.out:
    pop r8
    pop rcx
    pop rdx
    pop rdi
    pop rsi
    ret

; EAX kind, vol_name leaf. Return RBX=record or zero, RDX=first vacancy.
mv_lookup:
    mov ebx,[vol_dir]
    xor edx,edx
    test ebx,ebx
    jz .done
    mov r8d,eax
    lea r9d,[rbx+VOL_SLOTS*128]
.next:
    cmp dword [rbx],0
    jne .kind
    test edx,edx
    cmovz edx,ebx
    jmp .skip
.kind:
    cmp [rbx],r8d
    jne .skip
    lea esi,[rbx+VR_NAME]
    mov edi,vol_name
    mov ecx,6
    repe cmpsq
    je .done
.skip:
    add ebx,128
    cmp ebx,r9d
    jb .next
    xor ebx,ebx
.done:
    ret

; Refuse replacement of a record held by a reader or another writer.
mv_is_open:
    mov ecx,mv_handles
.next:
    cmp dword [rcx+D_KIND],0
    je .skip
    cmp [rcx+D_REC],ebx
    je .busy
.skip:
    add ecx,D_BYTES
    cmp ecx,mv_handles+D_BYTES*D_MAX
    jb .next
    clc
    ret
.busy:
    stc
    ret

mv_get:
    lea r12d,[rax-1]
    cmp r12d,D_MAX
    jae .bad
    shl r12d,6
    add r12d,mv_handles
    cmp dword [r12+D_KIND],0
    je .bad
    clc
    ret
.bad:
    stc
    ret

; ESI=path, EDX=0 read, 1 replace, 2 append. Writes are copy-on-write.
vfs_open:
    mv_enter
    cmp edx,2
    ja mv_invalid
    mov r14d,edx
    mov r12d,mv_handles
.slot:
    cmp dword [r12+D_KIND],0
    je .free
    add r12d,D_BYTES
    cmp r12d,mv_handles+D_BYTES*D_MAX
    jb .slot
    jmp mv_busy
.free:
    mov rdi,r12
    xor eax,eax
    mov ecx,8
    rep stosq
    call mv_path
    jc mv_invalid
    mov r13d,eax
    cmp eax,6
    je .sys
    cmp byte [vol_name],0
    je mv_invalid
    cmp eax,5
    je .fat
    cmp byte [vol_mounted],1
    jne mv_missing
    call mv_lookup
    test r14d,r14d
    jnz .writer
    test ebx,ebx
    jz mv_missing
    mov eax,[mv_writer]
    test eax,eax
    jz .can_read
    cmp [rax+D_REC],ebx
    je mv_busy
.can_read:
    mov [r12+D_REC],ebx
    mov eax,[rbx+VR_GEN]
    mov [r12+D_GEN],eax
    mov rax,[rbx+VR_BASE]
    mov [r12+D_BASE],rax
    mov rax,[rbx+VR_SIZE]
    mov [r12+D_SIZE],rax
    mov eax,[rbx+VR_CRC]
    mov [r12+D_CRC],eax
    jmp .publish
.writer:
    cmp r13d,2
    jne mv_ro
    cmp byte [vol_readonly],0
    jne mv_ro
    cmp dword [mv_writer],0
    jne mv_busy
    test ebx,ebx
    jnz .existing
    test edx,edx
    jz mv_full
    mov ebx,edx
.existing:
    call mv_is_open
    jc mv_busy
    mov [r12+D_REC],ebx
    mov [r12+D_MODE],r14d
    cmp r14d,2
    jne .claim
    cmp dword [rbx+VR_KIND],0
    je .claim
    call mv_append_copy
    jc mv_io
.claim:
    mov esi,vol_name
    mov edi,vol_name2
    mov ecx,6
    rep movsq
    mov [mv_writer],r12d
    jmp .publish
.fat:
    test r14d,r14d
    jnz mv_ro
    cmp byte [fat_mounted],1
    jne mv_missing
    call mv_fat_open
    jc mv_missing
    jmp .publish
.sys:
    test r14d,r14d
    jnz mv_ro
    mov eax,[term_cwd]
    call fs_lookup
    jc mv_missing
    call fs_file_entry
    jc mv_missing
    call fs_stream_open
    mov edi,[rbx+FE_SIZE]
    mov [r12+D_SIZE],rdi
    inc edi
    call kmalloc
    test eax,eax
    jz mv_nomem
    mov [r12+D_BUF],eax
    mov r15d,eax
.pull:
    call fs_pull
    jc .broken
    test ecx,ecx
    jz .publish
    mov edi,r15d
    mov esi,FS_SECTOR
    rep movsb
    mov r15d,edi
    jmp .pull
.broken:
    mov edi,[r12+D_BUF]
    call kfree
    jmp mv_corrupt
.publish:
    mov [r12+D_KIND],r13d
    mov eax,r12d
    sub eax,mv_handles
    shr eax,6
    inc eax
    jmp mv_value

vfs_size:
    mv_enter
    call mv_get
    jc mv_badfd
    mov rax,[r12+D_SIZE]
    jmp mv_value
vfs_seek:                            ; absolute 64-bit offset in RDX
    mv_enter
    call mv_get
    jc mv_badfd
    cmp dword [r12+D_MODE],0
    jne mv_invalid
    cmp rdx,[r12+D_SIZE]
    ja mv_invalid
    mov [r12+D_POS],rdx
    mov rax,rdx
    jmp mv_value

; EAX=handle, EDI=buffer, ECX=requested. Keep the stream position unchanged
; after an unsuccessful transfer. MyVolume reads use at most one bounce sector.
vfs_read:
    mv_enter
    call mv_get
    jc mv_badfd
    cmp dword [r12+D_MODE],0
    jne mv_badfd
    mov r14,[r12+D_POS]
    mov r13,[r12+D_SIZE]
    sub r13,r14
    mov ecx,ecx
    cmp r13,rcx
    cmova r13,rcx
    test r13,r13
    jz mv_ok
    mov esi,[r12+D_BUF]
    test esi,esi
    jz .stream
    add rsi,r14
    mov rcx,r13
    rep movsb
    jmp .done
.stream:
    mov ebp,r13d
.chunk:
    mov rdx,r14
    shr rdx,9
    add rdx,[r12+D_BASE]
    mov r15d,r14d
    and r15d,511
    jnz .partial
    cmp ebp,512
    jb .partial
    mov ecx,ebp
    shr ecx,9
    cmp ecx,128
    jbe .aligned
    mov ecx,128
.aligned:
    mov ebx,edi
    mov ah,2
    call vol_io
    jc mv_io
    shl ecx,9
    add rdi,rcx
    jmp .advance
.partial:
    mov ebx,vol_buf
    mov ecx,1
    mov ah,2
    call vol_io
    jc mv_io
    mov ecx,512
    sub ecx,r15d
    cmp ecx,ebp
    cmova ecx,ebp
    lea esi,[r15+vol_buf]
    mov eax,ecx
    rep movsb
    mov ecx,eax
.advance:
    add r14,rcx
    sub ebp,ecx
    jnz .chunk
.done:
    add [r12+D_POS],r13
    mov rax,r13
    jmp mv_value

; Load a bounded object for a parser. No bytes exposed to a loader until CRC
; and size are checked. ESI=path, ECX=maximum -> RAX=heap, RDX=byte length.
vfs_load:
    push rbx
    push r12
    push r13
    push r14
    xor edx,edx
    call vfs_open
    jc .failed
    mov ebx,eax
    call mv_get
    mov r13,[r12+D_SIZE]
    mov ecx,ecx
    cmp r13,rcx
    ja .large
    lea rdi,[r13+1]
    call kmalloc
    test rax,rax
    jz .memory
    mov r14,rax
    mov edi,eax
    mov eax,ebx
    mov ecx,r13d
    call vfs_read
    jc .discard
    cmp rax,r13
    jne .discard
    mov byte [r14+r13],0
    cmp dword [r12+D_KIND],4
    ja .ok
    xor eax,eax
    mov esi,r14d
    mov ecx,r13d
    call vol_crc
    cmp eax,[r12+D_CRC]
    jne .discard
.ok:
    mov eax,ebx
    call vfs_close
    mov rax,r14
    mov rdx,r13
    clc
    jmp .out
.discard:
    mov rdi,r14
    call kfree
    mov dword [mv_error],mv_err_crc
    jmp .close
.large:
    mov dword [mv_error],mv_err_path
    jmp .close
.memory:
    mov dword [mv_error],mv_err_mem
.close:
    mov eax,ebx
    call vfs_close
.failed:
    xor eax,eax
    stc
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
