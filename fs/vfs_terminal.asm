; Preview 2 read namespace: default paths and sys:/ refer to MyFS3;
; user:/ refers exclusively to the additional read-only FAT32 device.
; AL=1 for user, AL=0 for system; ESI advanced to relative FAT or absolute sys path.
vfs_path:
    xor eax,eax
    cmp dword [rsi],'sys:'
    jne .user
    cmp byte [rsi+4],'/'
    jne .default
    add esi,4
.default:
    ret
.user:
    cmp dword [rsi],'user'
    jne .default
    cmp word [rsi+4],':/'
    jne .default
    add esi,6
    inc eax
    ret
vfs_list_user:
    push rsi
    call p3_probe
    pop rsi
    jc vfs_missing
    cmp byte [p3_kind],2
    je e3_list
    cmp byte [p3_kind],3
    je p3_ntfs_refuse
    cmp byte [p3_kind],4
    je nt_list
    cmp byte [rsi],0
    jne vfs_invalid
    xor ebp,ebp
    call fx_scan
    jc vfs_invalid
    ret
; Lookup a root file, with signed/valid mount checks on every command.
vfs_open_user:
    push rsi
    call p3_probe
    pop rsi
    jc .mountfail
    cmp byte [p3_kind],2
    je e3_open_file
    cmp byte [p3_kind],3
    je p3_ntfs_fail
    cmp byte [p3_kind],4
    je nt_open
    call fx_parse
    jc .invalid
    mov ebp,1
    call fx_scan
    jc .invalid
    clc
    ret
.mountfail:
    mov esi,vfs_mount_msg
    stc
    ret
.invalid:
    mov esi,vfs_invalid_msg
    stc
    ret
vfs_cat_user:
    call vfs_open_user
    jc .end
    cmp byte [p3_kind],2
    je e3_cat
    cmp byte [p3_kind],4
    je nt_cat
    call fx_readfile
    jnc .end
    mov esi,vfs_invalid_msg
    stc
.end:
    ret
vfs_file_user:
    call vfs_open_user
    jc term_error
    mov esi,vfs_kind_unknown
    mov ecx,[fx_size]
    cmp ecx,4
    jb .print
    cmp byte [p3_kind],4
    jne .not_nt
    xor eax,eax
    call nt_sector
    jc nt_term_error
    cmp esi,fx_sector
    je .nt_sign
    push rcx
    mov edi,fx_sector
    xor eax,eax
    mov ecx,128
    rep stosd
    mov ecx,512
    cmp ecx,[fx_size]
    cmova ecx,[fx_size]
    mov edi,fx_sector
    rep movsb
    pop rcx
.nt_sign:
    mov esi,vfs_kind_unknown
    jmp .signature
.not_nt:
    cmp byte [p3_kind],2
    jne .fat_signature
    xor eax,eax
    call e3_logical
    jc e3_termfail
    mov esi,e3_data
    mov edi,fx_sector
    push rcx
    mov ecx,128
    rep movsd
    pop rcx
    jmp .signature
.fat_signature:
    mov eax,[fx_file]
    call fx_valid
    jc vfs_invalid
    call fx_lba
    call uide_read
    jc vfs_invalid
.signature:
    mov eax,[fx_sector]
    cmp eax,0x464c457f
    je .elf
    cmp eax,0x04034b50
    je .zip
    cmp eax,0x06054b50
    je .zip
    cmp eax,0xfeedfacf
    je .mach
    cmp eax,0xcffaedfe
    je .mach
    cmp eax,0xfeedface
    je .mach
    cmp eax,0xcefaedfe
    je .mach
    cmp eax,0xdbeeabed             ; ED AB EE DB
    je .rpm
    cmp ax,0x5a4d
    je .mz
    cmp ecx,8
    jb .print
    mov rax,0x0a3e686372613c21
    cmp [fx_sector],rax
    je .ar
    mov rax,0xe11ab1a1e011cfd0
    cmp [fx_sector],rax
    jne .print
    mov esi,vfs_kind_cfb
    jmp .print
.elf:
    mov esi,vfs_kind_elf
    jmp .print
.zip:
    mov esi,vfs_kind_zip
    jmp .print
.mach:
    mov esi,vfs_kind_mach
    jmp .print
.rpm:
    mov esi,vfs_kind_rpm
    jmp .print
.ar:
    mov esi,vfs_kind_ar
    jmp .print
.mz:
    mov esi,vfs_kind_mz
    cmp ecx,64
    jb .print
    mov eax,[fx_sector+60]
    cmp eax,64
    jb .print
    cmp eax,508
    ja .print
    lea edx,[rax+4]
    cmp edx,ecx
    ja .print
    cmp dword [abs fx_sector+rax],0x4550
    jne .print
    mov esi,vfs_kind_pe
.print:
    jmp term_puts
vfs_missing:
    mov esi,vfs_mount_msg
    jmp term_error
vfs_invalid:
    mov esi,vfs_invalid_msg
    jmp term_error
vfs_mount_msg db 'User FAT32 volume unavailable or invalid.',0
vfs_invalid_msg db 'User FAT32: name, data chain or size unsupported.',0
vfs_kind_unknown db 'Data (unrecognized header).',0
vfs_kind_elf db 'ELF signature (not executed).',0
vfs_kind_zip db 'ZIP container signature (not installed).',0
vfs_kind_mach db 'Mach-O signature (not executed).',0
vfs_kind_rpm db 'RPM lead signature (not installed).',0
vfs_kind_ar db 'ar container signature (not installed).',0
vfs_kind_cfb db 'Compound File signature (not proof of MSI).',0
vfs_kind_mz db 'DOS MZ signature (not proof of PE).',0
vfs_kind_pe db 'PE signature (not executed).',0
%include "fs/fat32_ro.asm"
%include "fs/volume_p3.asm"
%include "fs/ext4_p3.asm"

%include "fs/ntfs_p4.asm"
