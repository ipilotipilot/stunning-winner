; Single desktop owner, read-only view over secondary IDE. On-disk MBR primary
; partition 1 or unpartitioned volume; reject GPT unless explicitly verified.
section .bss
alignb 4
p3_base resd 1
p3_table resb 1                    ; 0 raw, 1 MBR primary 1, 2 GPT single volume
p3_kind resb 1                     ; 1 FAT32; 2 restricted ext4; 3 NTFS BPB
section .text
p3_probe:
    mov byte [p3_kind],0
    mov byte [p3_table],0
    mov dword [p3_base],0
    call uide_identify
    jc fx_bad
    mov eax,[fx_drive_sectors]
    mov [fx_volume_sectors],eax
    xor eax,eax
    call uide_read
    jc fx_bad
    ; A valid FAT or NTFS boot sector takes precedence over its overlapped MBR fields.
    call p3_sector_kind
    jnc .good
    cmp word [fx_sector+510],0xaa55
    jne .ext
    movzx eax,byte [fx_sector+450]
    test eax,eax
    jz .ext
    cmp eax,0xee
    je .gpt
    cmp eax,0x83
    je .mbr
    cmp eax,0x07
    je .mbr
    cmp eax,0x0b
    je .mbr
    cmp eax,0x0c
    jne fx_bad
.mbr:
    test byte [fx_sector+446],0x7f
    jnz fx_bad
    mov eax,[fx_sector+454]
    mov edx,[fx_sector+458]
    test eax,eax
    jz fx_bad
    test edx,edx
    jz fx_bad
    mov ecx,[fx_drive_sectors]
    sub ecx,eax
    jc fx_bad
    cmp edx,ecx
    ja fx_bad
    mov byte [p3_table],1
.selected:
    mov [p3_base],eax
    mov [fx_volume_sectors],edx
    xor eax,eax
    call uide_read
    jc fx_bad
    call p3_sector_kind
    jnc .good
    jmp .ext
.gpt:
    call p3_gpt
    jc fx_bad
    mov byte [p3_table],2
    jmp .selected
.ext:
    call e3_mount
    jc fx_bad
    mov byte [p3_kind],2
.good:
    clc
    ret
p3_sector_kind:
    cmp word [fx_sector+510],0xaa55
    jne fx_bad
    mov rax,0x202020205346544e
    cmp [fx_sector+3],rax
    je .ntfs
    cmp word [fx_sector+11],512
    jne fx_bad
    mov eax,[fx_volume_sectors]
    push rax
    call fx_mount
    pop rax
    jnc .mounted_fat
    mov [fx_volume_sectors],eax
    jmp fx_bad
.mounted_fat:
    mov byte [p3_kind],1
    clc
    ret
.ntfs:
    cmp word [fx_sector+11],512
    jne fx_bad
    movzx eax,byte [fx_sector+13]
    test eax,eax
    jz fx_bad
    lea edx,[rax-1]
    test eax,edx
    jnz fx_bad
    mov rax,[fx_sector+40]
    test rax,rax
    jz fx_bad
    mov edx,[fx_volume_sectors]
    cmp rax,rdx
    ja fx_bad
    mov byte [p3_kind],3
    call nt_mount
    jc .probe_only
    mov byte [p3_kind],4
.probe_only:
    clc
    ret
p3_ntfs_refuse:
    call p3_ntfs_fail
    jmp term_error
p3_ntfs_fail:
    mov esi,p3_ntfs_msg
    stc
    ret
p3_ntfs_msg db 'NTFS boot sector recognized; file access not enabled.',0
%include "fs/gpt_p3.asm"
; Read-only observation of the secondary IDE media, never mounts unknown data.
term_cmd_blkid:
    mov esi,p3_sys_id
    call term_puts
    call p3_probe
    jc .unknown
    movzx eax,byte [p3_kind]
    mov esi,[abs p3_names+rax*4]
    jmp term_puts
.unknown:
    mov esi,p3_unknown
    jmp term_puts
term_cmd_lsblk:
%ifdef RT_VFS
    cmp qword [vol_start],0
    je .legacy
    call sh_mounts
.legacy:
%endif
    mov esi,p3_sys_blk
    call term_puts
    call p3_probe
    ; Device capacity from ATA IDENTIFY (even if no volume was mountable).
    cmp dword [fx_drive_sectors],0
    je .absent
    mov esi,p3_ide
    call term_append
    mov ecx,[fx_drive_sectors]
    call term_num
    mov esi,p3_unit
    call term_puts
    cmp byte [p3_kind],0
    je .unknown
    movzx eax,byte [p3_table]
    mov esi,[abs p3_layout+rax*4]
    call term_append
    mov ecx,[p3_base]
    call term_num
    mov esi,p3_sectors
    call term_append
    mov ecx,[fx_volume_sectors]
    call term_num
    jmp term_newline
.absent:
    mov esi,p3_absent
    jmp term_puts
.unknown:
    mov esi,p3_unknown
    jmp term_puts
p3_names dd p3_unknown,p3_fat,p3_ext,p3_ntfs,p4_ntfs_ro
p4_ntfs_ro db 'user:/ TYPE=NTFS access=read-only (bounded directory/runlist profile)',0
p3_layout dd p3_raw,p3_mbr,p3_gpt_desc
p3_sys_id db 'sys:/ TYPE=MyFS3',0
p3_sys_blk db 'sys:/ system IDE disk, MyFS3',0
p3_unknown db 'user:/ no supported volume',0
p3_fat db 'user:/ TYPE=FAT32 access=read-only',0
p3_ext db 'user:/ TYPE=ext4 access=read-only (extent-leaf profile)',0
p3_ntfs db 'user:/ TYPE=NTFS access=boot-sector-probe-only',0
p3_ide db 'Secondary ATA master: ',0
p3_unit db ' sectors (512 bytes each)',0
p3_absent db 'Secondary ATA master unavailable.',0
p3_raw db 'user:/ raw, start=',0
p3_mbr db 'user:/ MBR p1, start=',0
p3_gpt_desc db 'user:/ GPT p1, start=',0
p3_sectors db ', sectors=',0
p3_stat:
    push rsi
    call p3_probe
    pop rsi
    jc vfs_missing
    cmp byte [p3_kind],2
    je .ext
    cmp byte [p3_kind],3
    je p3_ntfs_refuse
    cmp byte [p3_kind],4
    jne .fat
    call nt_open
    jc nt_term_error
    jmp .size
.fat:
    call fx_parse
    jc vfs_invalid
    mov ebp,1
    call fx_scan
    jc vfs_invalid
.size:
    mov esi,p3_size_label
    call term_append
    mov ecx,[fx_size]
    call term_num
    jmp term_newline
.ext:
    call e3_walk
    jc e3_termfail
    mov esi,p3_ino_label
    call term_append
    mov ecx,[e3_ino]
    call term_num
    mov esi,p3_size_label
    call term_append
    mov ecx,[fx_size]
    call term_num
    mov esi,p3_uid_label
    call term_append
    mov ecx,[e3_uid]
    call term_num
    mov esi,p3_gid_label
    call term_append
    mov ecx,[e3_gid]
    call term_num
    mov esi,p3_mode_label
    call term_append
    mov ecx,9
.octal:
    mov eax,[e3_perm]
    shr eax,cl
    and al,7
    add al,'0'
    call term_emit
    sub ecx,3
    jnc .octal
    jmp term_newline
p3_ino_label db 'inode=',0
p3_size_label db ' bytes=',0
p3_uid_label db ' uid=',0
p3_gid_label db ' gid=',0
p3_mode_label db ' mode=',0
