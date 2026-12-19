; Keep the existing system filesystem and secondary read-only drivers.
; Prefix sys:/ is always the escape to MyFS3 if a mount hides a directory.
sh_volume_path:
    cmp qword [vol_start],0
    jne .check
    cmp qword [fat_start],0
    je .legacy
.check:
    call mv_path
    jc .new
    cmp eax,6
    jb .new
.legacy:
    xor eax,eax
    ret
.new:
    test eax,eax
    jnz .done
    mov al,255
.done:
    test eax,eax
    ret
sh_volume_error:
    mov esi,[mv_error]
    jmp term_error
sh_volume_missing:
    mov esi,mv_err_missing
    jmp term_error
sh_volume_ls:
    cmp eax,5
    ja term_usage
    cmp byte [vol_name],0
    jne term_not_dir
    cmp eax,5
    je .fat
    cmp byte [vol_mounted],0
    je sh_volume_missing
    mov r12d,eax
    mov ebx,[vol_dir]
    lea r13d,[rbx+VOL_SLOTS*128]
.next:
    cmp [rbx+VR_KIND],r12d
    jne .skip
    lea esi,[rbx+VR_NAME]
    call term_append
    mov al,' '
    call term_emit
    mov rcx,[rbx+VR_SIZE]
    call term_num
    call term_newline
.skip:
    add ebx,128
    cmp ebx,r13d
    jb .next
    ret
.fat:
    cmp byte [fat_mounted],0
    je sh_volume_missing
    call mv_fat_probe
    jc sh_volume_missing
    mov byte [mv_fat_active],1
    xor ebp,ebp
    call fx_scan
    mov byte [mv_fat_active],0
    jc sh_volume_missing
    ret

sh_volume_stat:
    xor edx,edx
    call vfs_open
    jc sh_volume_error
    mov r12d,eax
    call vfs_size
    mov rcx,rax
    mov esi,term_file_word
    call term_append
    mov al,' '
    call term_emit
    call term_num
    mov esi,.bytes
    call term_puts
    mov eax,r12d
    jmp vfs_close
.bytes db ' bytes',0

sh_volume_cat:
    xor edx,edx
    call vfs_open
    jc .err
    mov r12d,eax
    xor r13d,r13d
.next:
    mov edi,sh_io
    mov ecx,4096
    mov eax,r12d
    call vfs_read
    jc .bad
    test eax,eax
    jz .done
    mov r14d,eax
    mov ecx,eax
    mov esi,sh_io
    mov eax,r13d
    call vol_crc
    mov r13d,eax
    mov ecx,r14d
    mov esi,sh_io
.emit:
    lodsb
    call term_emit
    loop .emit
    jmp .next
.done:
    mov eax,r12d
    push r12
    call mv_get
    cmp dword [r12+D_KIND],5
    jae .valid
    cmp r13d,[r12+D_CRC]
    jne .crc
.valid:
    pop r12
    mov eax,r12d
    call vfs_close
    ret
.crc:
    pop r12
    mov dword [mv_error],mv_err_crc
.bad:
    mov eax,r12d
    call vfs_close
.err:
    mov esi,[mv_error]
    stc
    ret

sh_volume_store:
    mov edi,term_scratch
    mov edx,1
    cmp byte [term_store_mode],3
    jne .save
    inc edx
.save:
    call vfs_store
    jc sh_volume_error
    ret

; Stream into a new allocation using 4096 bytes of scratch, even when the
; source or destination exceeds the MyFS3 cache size.
sh_volume_copy:
    xor edx,edx
    mov esi,[term_arg1]
    call vfs_open
    jc sh_volume_error
    mov r12d,eax
    mov esi,[term_arg2]
    mov edx,1
    call vfs_open
    jc .read_error
    mov r13d,eax
    xor r14d,r14d
.loop:
    mov eax,r12d
    mov edi,sh_io
    mov ecx,4096
    call vfs_read
    jc .abort
    test eax,eax
    jz .done
    mov ecx,eax
    mov esi,sh_io
    mov eax,r13d
    call vfs_write
    jc .abort
    mov eax,r14d
    call vol_crc
    mov r14d,eax
    jmp .loop
.done:
    mov eax,r12d
    push r12
    call mv_get
    cmp dword [r12+D_KIND],5
    jae .valid
    cmp [r12+D_CRC],r14d
    jne .crc
.valid:
    pop r12
    mov eax,r12d
    call vfs_close
    mov eax,r13d
    call vfs_close
    jc sh_volume_error
    ret
.crc:
    pop r12
    mov dword [mv_error],mv_err_crc
.abort:
    mov eax,r13d
    call vfs_abort
.read_error:
    mov eax,r12d
    call vfs_close
    jmp sh_volume_error

term_cmd_mount:
    cmp dword [term_argc],0
    je sh_mounts
    call sh_volume_which
    jc term_usage
    call mv_mount
    jc sh_volume_error
    jmp sh_mounts
term_cmd_umount:
    call sh_volume_which
    jc term_usage
    call mv_umount
    jc sh_volume_error
    jmp sh_mounts
sh_volume_which:
    call mv_path
    jc .bad
    cmp byte [vol_name],0
    jne .bad
    cmp eax,5
    ja .bad
    sete al
    movzx eax,al
    clc
    ret
.bad:
    stc
    ret
sh_mounts:
    mov esi,.sys
    call term_puts
    cmp byte [vol_mounted],0
    je .fat
    mov esi,.mbr
    cmp byte [vol_gpt],0
    je .show
    mov esi,.gpt
.show:
    call term_append
    mov rcx,[vol_sectors]
    shl rcx,9
    call term_num
    mov esi,.unit
    call term_puts
.fat:
    cmp byte [fat_mounted],0
    je .end
    mov esi,.fat_label
    call term_puts
.end:
    ret
.sys db 'MyFS3  /  system',0
.mbr db 'MyVolume MBR /bin /data /apps /packages  ',0
.gpt db 'MyVolume GPT /bin /data /apps /packages  ',0
.unit db ' B',0
.fat_label db 'FAT32  /fat  read only',0

term_cmd_lsof:
    mov esi,.head
    call term_puts
    mov ebx,mv_handles
.next:
    cmp dword [rbx+D_KIND],0
    je .skip
    mov ecx,[rbx+D_OWNER]
    call term_num
    mov al,' '
    call term_emit
    mov eax,[rbx+D_KIND]
    mov esi,[mv_kind_names+rax*4]
    call term_append
    mov al,' '
    call term_emit
    mov rcx,[rbx+D_POS]
    call term_num
    mov al,'/'
    call term_emit
    mov rcx,[rbx+D_SIZE]
    call term_num
    call term_newline
.skip:
    add ebx,D_BYTES
    cmp ebx,mv_handles+D_BYTES*D_MAX
    jb .next
    ret
.head db 'PID VOLUME POSITION/SIZE',0

section .bss
alignb 16
sh_io resb 4096
section .text
