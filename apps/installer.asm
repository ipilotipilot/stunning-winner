; MyOS Preview 3 graphical Legacy BIOS installer. Desktop-thread only.
; The normal system disk is never an install destination. In addition to
; the media footer, sector count and QEMU fw_cfg signature, require a
; dedicated virtual ATA serial/model, a completely blank disk, and an
; explicit final confirmation. No fallback target. Sector 0 is published last.
%define INS_SECTORS 4096
%define INS_PAYLOAD 4097
section .bss
alignb 16
ins_sector resb 512
ins_other resb 512
section .text
installer_open db 0
ins_checked db 0
ins_media db 0
ins_state db 0                 ; 0 welcome 1 target 2 review 3 confirm 4 busy 5 done 6 error
ins_target_ok db 0
ins_hash dd 0
ins_num times 28 db 0
ins_model times 42 db 0
ins_capacity dd 0
ins_progress dd 0
ins_phase dd 0
ins_detail dd 0
ins_footer db 'MYOS-SETUP-03',0,0,0       ; 16 bytes
ins_serial db 'MYOS-P3-INSTALL     '     ; ATA serial field in display order
ins_qmodel db 'QEMU HARDDISK'
inst_title db 'MyOS Installer',0
inst_button db 'Installer',0
ins_editorial db 'MYOS  /  RELEASE ENGINEERING',0
ins_badge db 'PREVIEW 03',0
ins_panel db 'Installation assistant',0
ins_nav db 'TARGET   /   REVIEW   /   INSTALL',0
ins_welcome db 'Welcome to MyOS',0
ins_w1 db 'Install a bootable system on a new virtual disk.',0
ins_w2 db 'Your running system is never the target.',0
ins_w3 db 'Legacy BIOS  /  x86-64  /  MyFS3',0
ins_disk db 'Choose the target disk',0
ins_device db 'Secondary master',0
ins_model_label db 'ATA model',0
ins_cap_label db 'Sectors (512 B)',0
ins_safe db 'Approved lab disk; blank check before writing.',0
ins_unsupported db 'Unavailable: no approved virtual target.',0
ins_nomedia db 'Open the installer IMG to enable installation.',0
ins_plan db 'Review the installation',0
ins_p1 db 'Source: embedded release image (read only).',0
ins_p2 db 'Target: 2 MiB / secondary IDE / new disk only.',0
ins_p3 db 'System format: MyFS3, whole disk, no partitions.',0
ins_p4 db 'No NTFS or ext4 system driver is certified.',0
ins_confirm db 'Confirm disk installation',0
ins_c1 db 'Only a fully blank tagged disk will be accepted.',0
ins_c2 db 'Click Install or press I to authorize writing.',0
ins_c3 db 'Back cancels confirmation without changing data.',0
ins_finish db 'Installation verified',0
ins_f1 db 'All 4096 sectors match the release image.',0
ins_f2 db 'Shut down, detach the setup media, then boot',0
ins_f3 db 'the installed disk as the primary IDE master.',0
ins_error db 'Installation stopped',0
ins_ioerr db 'Disk I/O failed; do not boot an incomplete disk.',0
ins_codeerr db 'Invalid embedded payload. No installation.',0
ins_nonzero db 'Refused: target contains data. Nothing written.',0
ins_verifyerr db 'Read-back differs. Do not boot this disk.',0
ins_nodisk db 'Refused: media or target identity changed.',0
ins_busy db 'Installing MyOS',0
ins_authsource db 'Checking source integrity',0
ins_scanning db 'Checking all target sectors are blank',0
ins_copying db 'Copying system (boot sector held back)',0
ins_matching db 'Verifying application and system sectors',0
ins_finalcheck db 'Verifying the complete bootable disk',0
ins_units db '/ 4096 sectors',0
ins_back db 'Back',0
ins_next db 'Continue',0
ins_go db 'Install',0
ins_rescan db 'Rescan',0
ins_leave db 'Close',0
ins_log_start db 'P3 Installer: bootable setup media',0
ins_log_review db 'P3 Installer: review, no writes',0
ins_log_confirm db 'P3 Installer: explicit confirmation required',0
ins_log_done db 'P3 Installer: all 4096 sectors verified',0
ins_log_back db 'P3 Installer: cancelled before writing',0
ins_log_reject db 'P3 Installer: no eligible target; no write',0

; Read a sector from the primary IDE system/media. EAX LBA, EDI dest.
ins_source_read:
    pusha
    cmp eax,[ata_sectors]
    jae .bad
    cmp eax,INS_PAYLOAD+INS_SECTORS
    jae .bad
    mov r9d,0x1f0
    mov r8b,0x20
    call ins_transfer
    popa
    ret
.bad:
    popa
    stc
    ret

; Never probe fw_cfg or secondary ATA on ordinary system media.
installer_boot_once:
    cmp byte [ins_checked],0
    jne .done
    mov byte [ins_checked],1
    cmp byte [ata_present],1
    jne .done
    cmp dword [ata_sectors],INS_PAYLOAD+INS_SECTORS
    jne .done
    pusha
    mov eax,INS_SECTORS
    mov edi,ins_sector
    call ins_source_read
    jc .out
    mov esi,ins_footer
    mov ecx,16
    repe cmpsb
    jne .out
    mov eax,[ins_sector+16]
    mov [ins_hash],eax
    mov edx,0x510
    xor eax,eax
    out dx,ax
    inc edx
    in al,dx
    cmp al,'Q'
    jne .out
    in al,dx
    cmp al,'E'
    jne .out
    in al,dx
    cmp al,'M'
    jne .out
    in al,dx
    cmp al,'U'
    jne .out
    mov byte [ins_media],1
    call installer_enter
    mov al,APP_ABOUT
    call window_open
    LOG ins_log_start
.out:
    popa
.done:
    ret

installer_enter:
    mov byte [monitor_open],0
    mov byte [installer_open],1
    mov byte [ins_state],0
    ret
installer_exit:
    mov byte [installer_open],0
    mov byte [ins_state],0
    ret

; IDENTIFY on secondary. Preserve display model/capacity from actual
; identity, but trust only exact serial, QEMU model, LBA and sector format.
ins_identify:
    pusha
    mov byte [ins_target_ok],0
    mov byte [ins_model],0
    mov dword [ins_capacity],0
    cmp byte [ins_media],1
    jne .end
    call uide_identify
    jc .end
    mov eax,[fx_drive_sectors]
    mov [ins_capacity],eax
    mov esi,fx_sector+54
    mov edi,ins_model
    mov ecx,20
.model:
    lodsw
    xchg al,ah
    stosw
    loop .model
    mov byte [rdi],0
.trim:
    cmp edi,ins_model
    je .ids
    cmp byte [rdi-1],' '
    jne .ids
    dec edi
    mov byte [rdi],0
    jmp .trim
.ids:
    cmp dword [ins_capacity],INS_SECTORS
    jne .end
    mov esi,ins_qmodel
    mov edi,ins_model
    mov ecx,13
    repe cmpsb
    jne .end
    cmp byte [rdi],0
    jne .end
    mov esi,fx_sector+20
    mov edi,ins_serial
    mov ecx,10
.serial:
    lodsw
    xchg al,ah
    cmp ax,[rdi]
    jne .end
    add edi,2
    loop .serial
    mov byte [ins_target_ok],1
.end:
    popa
    ret

; EAX=LBA, R8B=ATA READ/WRITE, EDI=buffer. Only 4096 sectors are addressable.
; Caller serializes the operation in the desktop thread; no disk calls from ISR.
ins_sector_io:
    pusha
    cmp byte [ins_target_ok],1
    jne .bad
    cmp byte [ins_state],4
    jne .bad
    cmp eax,INS_SECTORS
    jae .bad
    mov r9d,0x170
    call ins_transfer
    popa
    ret
.bad:
    popa
    stc
    ret

; Private LBA28 transactions with bounded PIT-based waits. The default ATA
; driver's tiny fixed cycle budget is not suitable for a 4-MiB installation
; pass on an oversubscribed TCG machine. Never issue a second write on errors.
ins_delay:
    lea edx,[r9+0x206]                  ; alternate status
    in al,dx
    in al,dx
    in al,dx
    in al,dx
    ret

; R9D base 0x170/0x1f0; BL expected DRQ (8/0) or 16 for precommand idle,
; for which ERR from a previous command is not yet a new-command error.
ins_wait:
    mov r10,[ticks]
    add r10,5*TIMER_HZ
    mov r11d,0xffffff
    lea edx,[r9+0x206]
.poll:
    in al,dx
    test al,al
    jz .bad
    cmp al,255
    je .bad
    test al,0x80
    jnz .retry
    cmp bl,16
    je .pre
    test al,0x21
    jnz .bad
    and al,8
    cmp al,bl
    je .ok
    jmp .retry
.pre:
    test al,8
    jz .ok
.retry:
    dec r11d
    jz .bad                             ; finite fallback even with no PIT
    test r11d,0x3ff
    jnz .poll
    cmp [ticks],r10
    jae .bad
    pause
    jmp .poll
.ok:
    clc
    ret
.bad:
    stc
    ret

ins_transfer:
    mov ebp,eax
    lea edx,[r9+6]
    mov eax,ebp
    shr eax,24
    and eax,15
    or eax,0xe0
    out dx,al
    call ins_delay
    mov bl,16
    call ins_wait
    jc .end
    lea edx,[r9+2]
    mov al,1
    out dx,al
    inc edx
    mov eax,ebp
    out dx,al
    inc edx
    shr eax,8
    out dx,al
    inc edx
    shr eax,8
    out dx,al
    lea edx,[r9+7]
    mov al,r8b
    out dx,al
    call ins_delay
    mov bl,8
    call ins_wait
    jc .end
    mov edx,r9d
    mov ecx,256
    cmp r8b,0x30
    je .write
    rep insw
    jmp .complete
.write:
    mov esi,edi
    rep outsw
.complete:
    call ins_delay
    xor ebx,ebx
    jmp ins_wait
.end:
    ret

ins_flush:
    pusha
    mov r9d,0x170
    mov bl,16
    call ins_wait
    jc .end
    lea edx,[r9+7]
    mov al,0xe7
    out dx,al
    call ins_delay
    xor ebx,ebx
    call ins_wait
.end:
    popa
    ret

installer_language:
    xor byte [ins_ru],1
    LOG ins_lang_changed
    ret
installer_keyboard:
    call toggle_language
    LOG ins_key_changed
    ret
installer_key:
    cmp byte [ins_state],0
    jne .navigation
    cmp ah,0x26                 ; physical L, independent of layout
    je installer_language
    cmp ah,0x14                 ; T
    je toggle_theme
.navigation:
    cmp ah,0x17                 ; physical I
    je installer_confirmed
    cmp al,27
    je installer_back
    cmp al,8
    je installer_back
    cmp al,'i'
    je installer_confirmed
    cmp al,'r'
    je installer_scan
    cmp al,13
    je installer_next
    ret
installer_click:
    cmp byte [ins_state],0
    jne .navigation
    cmp ebx,208
    jb .navigation
    cmp ebx,230
    jae .navigation
    cmp eax,20
    jb .no
    cmp eax,162
    jb installer_language
    cmp eax,167
    jb .no
    cmp eax,308
    jb installer_keyboard
    cmp eax,313
    jb .no
    cmp eax,454
    jb toggle_theme
    ret
.navigation:
    cmp ebx,264
    jb .no
    cmp ebx,286
    jae .no
    cmp eax,20
    jb .no
    cmp eax,112
    jb installer_back
    cmp eax,332
    jb .no
    cmp eax,460
    jae .no
    cmp byte [ins_state],3
    je installer_confirmed
    jmp installer_next
.no:
    ret

installer_back:
    cmp byte [ins_state],3
    jne .first
    LOG ins_log_back
.first:
    cmp byte [ins_state],0
    je installer_exit
    cmp byte [ins_state],4
    je .no
    cmp byte [ins_state],5
    jae installer_exit
    dec byte [ins_state]
.no:
    ret
installer_scan:
    cmp byte [ins_state],1
    jne .end
    call ins_identify
.end:
    ret
installer_next:
    cmp byte [ins_state],0
    je .to_target
    cmp byte [ins_state],1
    je .review
    cmp byte [ins_state],2
    je .to_confirm
    cmp byte [ins_state],5
    jae installer_exit
    ret                           ; Enter never authorizes disk writes.
.to_target:
    mov byte [ins_state],1
    jmp ins_identify
.review:
    call ins_identify
    cmp byte [ins_target_ok],1
    jne .reject
    mov byte [ins_state],2
    LOG ins_log_review
    ret
.reject:
    LOG ins_log_reject
    ret
.to_confirm:
    mov byte [ins_state],3
    LOG ins_log_confirm
    ret
installer_confirmed:
    cmp byte [ins_state],3
    jne .no
    pusha
    call ins_identify
    cmp byte [ins_target_ok],1
    jne .nodisk
    mov byte [ins_state],4
    mov dword [ins_phase],ins_authsource
    mov r13d,0x811c9dc5       ; FNV-1a, accidental corruption check only.
    xor r12d,r12d
.hash:
    call ins_progress_refresh
    lea eax,[r12d+INS_PAYLOAD]
    mov edi,ins_sector
    call ins_source_read
    jc .ioerr
    test r12d,r12d
    jnz .hashbytes
    cmp dword [ins_sector+5],'MYOS'
    jne .badimage
    cmp word [ins_sector+9],'04'
    jne .badimage
    cmp word [ins_sector+510],0xaa55
    jne .badimage
.hashbytes:
    mov esi,ins_sector
    mov ecx,512
.bytes:
    movzx eax,byte [rsi]
    inc esi
    xor r13d,eax
    imul r13d,0x1000193
    loop .bytes
    inc r12d
    cmp r12d,INS_SECTORS
    jb .hash
    cmp r13d,[ins_hash]
    jne .badimage
    xor r12d,r12d
    mov dword [ins_phase],ins_scanning
.blank:
    call ins_progress_refresh
    mov eax,r12d
    mov edi,ins_other
    mov r8b,0x20
    call ins_sector_io
    jc .ioerr
    xor eax,eax
    mov ecx,64
    repe scasq
    jne .notblank
    inc r12d
    cmp r12d,INS_SECTORS
    jb .blank
    mov r12d,1
    mov dword [ins_phase],ins_copying
.copy:
    call ins_progress_refresh
    lea eax,[r12d+INS_PAYLOAD]
    mov edi,ins_sector
    call ins_source_read
    jc .ioerr
    mov eax,r12d
    mov r8b,0x30
    call ins_sector_io
    jc .ioerr
    inc r12d
    cmp r12d,INS_SECTORS
    jb .copy
    call ins_flush
    jc .ioerr
    mov dword [ins_phase],ins_matching
    mov r12d,1
    call .verify
    jc .mismatch
    mov eax,INS_PAYLOAD
    mov edi,ins_sector
    call ins_source_read
    jc .ioerr
    xor eax,eax
    mov r8b,0x30
    call ins_sector_io
    jc .ioerr
    call ins_flush
    jc .ioerr
    mov dword [ins_phase],ins_finalcheck
    xor r12d,r12d
    call .verify
    jc .mismatch
    mov byte [ins_state],5
    LOG ins_log_done
    popa
.no:
    ret
.verify:
    call ins_progress_refresh
    mov r14d,3
.read_pair:
    lea eax,[r12d+INS_PAYLOAD]
    mov edi,ins_sector
    call ins_source_read
    jc .read_failed
    mov eax,r12d
    mov edi,ins_other
    mov r8b,0x20
    call ins_sector_io
    jc .read_failed
    ; A completed transaction with different bytes is a hard failure;
    ; never retry or hide it, and never retry writes.
    mov esi,ins_sector
    mov ecx,64
    repe cmpsq
    jne .different
    inc r12d
    cmp r12d,INS_SECTORS
    jb .verify
    clc
    ret
.read_failed:
    dec r14d
    jnz .read_pair
    mov esi,ins_ioerr
    jmp .record
.different:
    mov esi,ins_verifyerr
.record:
    mov [ins_detail],esi
    mov esi,[ins_phase]
    mov rax,r12
    call log_hex
.vf_bad:
    stc
    ret
.ioerr:
    mov esi,[ins_phase]
    mov rax,r12
    call log_hex
    mov esi,ins_ioerr
    jmp .error
.badimage:
    mov esi,ins_codeerr
    jmp .error
.notblank:
    mov esi,ins_nonzero
    jmp .error
.nodisk:
    mov esi,ins_nodisk
    jmp .error
.mismatch:
    mov esi,[ins_detail]
.error:
    mov [ins_detail],esi
    mov byte [ins_state],6
    call serial_log
    popa
    ret
ins_progress_refresh:
    ; Show completed sectors, not elapsed time. The UI is synchronous.
    cmp r12d,1
    jbe .refresh
    test r12d,1023
    jnz .end
.refresh:
    mov [ins_progress],r12d
    pusha
    call render
    popa
.end:
    ret

%macro INS_TEXT 4
    mov eax,%1
    mov ebx,%2
    mov esi,%3
    mov edi,%4
    call installer_tr
    call draw_ui_text
%endmacro
%macro INS_BUTTON 4
    mov eax,%1
    mov ebx,%2
    mov ecx,%3
    mov esi,%4
    call installer_tr
    call draw_button
%endmacro
installer_draw:
    pusha
    RECT 0,0,480,304,C_PAPER
    RECT 0,0,480,46,C_DEEP
    INS_TEXT 20,8,ins_editorial,C_WHITE
    INS_TEXT 20,26,ins_nav,C_AQUA
    INS_TEXT 382,15,ins_badge,C_WHITE
    mov eax,12
    mov ebx,54
    mov ecx,456
    mov edx,192
    mov edi,C_WHITE
    call rounded_rect
    RECT 22,69,4,22,C_ACCENT
    movzx eax,byte [ins_state]
    mov esi,[ins_titles+rax*4]
    mov eax,36
    mov ebx,73
    mov edi,C_INK
    call installer_tr
    call draw_ui_text
    RECT 22,99,433,1,C_LINE
    movzx eax,byte [ins_state]
    jmp [ins_bodies+rax*8]
.welcome:
    INS_TEXT 24,118,ins_w1,C_INK
    INS_TEXT 24,148,ins_w2,C_MUTED
    INS_TEXT 24,175,ins_w3,C_ACCENT
    INS_BUTTON 20,208,142,ins_language
    INS_BUTTON 167,208,141,ins_keyboard
    INS_BUTTON 313,208,141,ins_theme
    jmp .nav
.target:
    INS_TEXT 24,115,ins_device,C_ACCENT
    INS_TEXT 24,145,ins_model_label,C_MUTED
    INS_TEXT 172,145,ins_model,C_INK
    INS_TEXT 24,168,ins_cap_label,C_MUTED
    mov eax,[ins_capacity]
    mov edi,ins_num
    call decimal
    INS_TEXT 172,168,ins_num,C_INK
    mov esi,ins_safe
    cmp byte [ins_target_ok],1
    je .stat
    mov esi,ins_unsupported
    cmp byte [ins_media],1
    je .stat
    mov esi,ins_nomedia
.stat:
    mov eax,24
    mov ebx,203
    mov edi,C_ACCENT
    call installer_tr
    call draw_ui_text
    jmp .nav
.plan:
    INS_TEXT 24,119,ins_p1,C_INK
    INS_TEXT 24,143,ins_p2,C_INK
    INS_TEXT 24,167,ins_p3,C_INK
    INS_TEXT 24,206,ins_p4,C_MUTED
    jmp .nav
.confirm:
    INS_TEXT 24,120,ins_c1,C_INK
    INS_TEXT 24,147,ins_c2,C_INK
    INS_TEXT 24,201,ins_c3,C_MUTED
    jmp .nav
.working:
    mov esi,[ins_phase]
    mov eax,24
    mov ebx,123
    mov edi,C_INK
    call installer_tr
    call draw_ui_text
    mov eax,[ins_progress]
    mov edi,ins_num
    call decimal
    INS_TEXT 24,161,ins_num,C_ACCENT
    INS_TEXT 78,161,ins_units,C_MUTED
    RECT 24,198,426,5,C_LIGHT
    mov eax,[ins_progress]
    imul eax,426
    shr eax,12
    mov ecx,eax
    RECT 24,198,ecx,5,C_ACCENT
    jmp .end
.success:
    INS_TEXT 24,119,ins_f1,C_ACCENT
    INS_TEXT 24,154,ins_f2,C_INK
    INS_TEXT 24,178,ins_f3,C_INK
    jmp .nav
.error:
    mov esi,[ins_detail]
    mov eax,24
    mov ebx,125
    mov edi,C_RED
    call installer_tr
    call draw_ui_text
.nav:
    INS_BUTTON 20,264,92,ins_back
    mov esi,ins_next
    cmp byte [ins_state],3
    jne .last
    mov esi,ins_go
.last:
    cmp byte [ins_state],5
    jb .button
    mov esi,ins_leave
.button:
    mov eax,332
    mov ebx,264
    mov ecx,128
    call installer_tr
    call draw_button
.end:
    popa
    ret
ins_titles dd ins_welcome,ins_disk,ins_plan,ins_confirm,ins_busy,ins_finish,ins_error
ins_bodies dq installer_draw.welcome,installer_draw.target,installer_draw.plan,installer_draw.confirm,installer_draw.working,installer_draw.success,installer_draw.error

ins_ru db 0
ins_lang_changed db "Installer language changed",0
ins_key_changed db "Installer keyboard layout changed",0
ins_language db 'Language / L',0
ins_keyboard db 'Layout / F7',0
ins_theme db 'Theme / T',0
installer_tr:
    cmp byte [ins_ru],0
    je .end
    push rdx
    mov edx,ins_translations
.next:
    cmp dword [rdx],0
    je .done
    cmp esi,[rdx]
    je .hit
    add edx,8
    jmp .next
.hit:
    mov esi,[rdx+4]
.done:
    pop rdx
.end:
    ret
ins_translations:
    dd ins_editorial,ru_ins_editorial
    dd ins_badge,ru_ins_badge
    dd ins_nav,ru_ins_nav
    dd ins_welcome,ru_ins_welcome
    dd ins_w1,ru_ins_w1
    dd ins_w2,ru_ins_w2
    dd ins_w3,ru_ins_w3
    dd ins_disk,ru_ins_disk
    dd ins_device,ru_ins_device
    dd ins_model_label,ru_ins_model_label
    dd ins_cap_label,ru_ins_cap_label
    dd ins_safe,ru_ins_safe
    dd ins_unsupported,ru_ins_unsupported
    dd ins_nomedia,ru_ins_nomedia
    dd ins_plan,ru_ins_plan
    dd ins_p1,ru_ins_p1
    dd ins_p2,ru_ins_p2
    dd ins_p3,ru_ins_p3
    dd ins_p4,ru_ins_p4
    dd ins_confirm,ru_ins_confirm
    dd ins_c1,ru_ins_c1
    dd ins_c2,ru_ins_c2
    dd ins_c3,ru_ins_c3
    dd ins_finish,ru_ins_finish
    dd ins_f1,ru_ins_f1
    dd ins_f2,ru_ins_f2
    dd ins_f3,ru_ins_f3
    dd ins_error,ru_ins_error
    dd ins_ioerr,ru_ins_ioerr
    dd ins_codeerr,ru_ins_codeerr
    dd ins_nonzero,ru_ins_nonzero
    dd ins_verifyerr,ru_ins_verifyerr
    dd ins_nodisk,ru_ins_nodisk
    dd ins_busy,ru_ins_busy
    dd ins_authsource,ru_ins_authsource
    dd ins_scanning,ru_ins_scanning
    dd ins_copying,ru_ins_copying
    dd ins_matching,ru_ins_matching
    dd ins_finalcheck,ru_ins_finalcheck
    dd ins_units,ru_ins_units
    dd ins_back,ru_ins_back
    dd ins_next,ru_ins_next
    dd ins_go,ru_ins_go
    dd ins_leave,ru_ins_leave
    dd ins_language,ru_ins_language
    dd ins_keyboard,ru_ins_keyboard
    dd ins_theme,ru_ins_theme
    dd 0,0
ru_ins_editorial db 'MYOS  /  УСТАНОВКА СИСТЕМЫ',0
ru_ins_badge db 'PREVIEW 03',0
ru_ins_nav db 'ДИСК  /  ПЛАН  /  УСТАНОВКА',0
ru_ins_welcome db 'Добро пожаловать в MyOS',0
ru_ins_w1 db 'Установите MyOS на новый виртуальный диск.',0
ru_ins_w2 db 'Работающая система никогда не бывает целью.',0
ru_ins_w3 db 'Legacy BIOS  /  x86-64  /  MyFS3',0
ru_ins_disk db 'Выбор целевого диска',0
ru_ins_device db 'Вторичный канал IDE / master',0
ru_ins_model_label db 'Модель ATA',0
ru_ins_cap_label db 'Секторы (512 Б)',0
ru_ins_safe db 'Диск опознан. Перед записью проверим пустоту.',0
ru_ins_unsupported db 'Нет подходящего виртуального диска.',0
ru_ins_nomedia db 'Для установки загрузитесь с установочного IMG.',0
ru_ins_plan db 'Параметры установки',0
ru_ins_p1 db 'Источник: встроенный образ релиза (только чтение).',0
ru_ins_p2 db 'Цель: новый диск 2 МиБ на втором канале IDE.',0
ru_ins_p3 db 'Формат: MyFS3 на всём диске, без разделов.',0
ru_ins_p4 db 'Драйверы NTFS и ext4 не готовы для установки.',0
ru_ins_confirm db 'Подтверждение записи',0
ru_ins_c1 db 'Можно установить лишь на пустой диск MyOS.',0
ru_ins_c2 db 'Нажмите «Установить» или клавишу I.',0
ru_ins_c3 db '«Назад» отменяет подтверждение без записи.',0
ru_ins_finish db 'Установка проверена',0
ru_ins_f1 db 'Все 4096 секторов совпали с образом релиза.',0
ru_ins_f2 db 'Выключите ВМ, отключите установочный образ',0
ru_ins_f3 db 'и загрузите новый диск как основной IDE.',0
ru_ins_error db 'Установка остановлена',0
ru_ins_ioerr db 'Ошибка ввода-вывода. Не загружайте этот диск.',0
ru_ins_codeerr db 'Образ повреждён. Установка отменена.',0
ru_ins_nonzero db 'На диске есть данные. Ничего не записано.',0
ru_ins_verifyerr db 'Диск не прошёл сверку. Не загружайте его.',0
ru_ins_nodisk db 'Источник или целевой диск изменился.',0
ru_ins_busy db 'Установка MyOS',0
ru_ins_authsource db 'Проверка целостности образа системы',0
ru_ins_scanning db 'Проверка всех секторов на отсутствие данных',0
ru_ins_copying db 'Копирование без публикации загрузочного сектора',0
ru_ins_matching db 'Сверка системы перед записью загрузчика',0
ru_ins_finalcheck db 'Сверка готового загрузочного диска',0
ru_ins_units db '/ 4096 секторов',0
ru_ins_back db 'Назад',0
ru_ins_next db 'Далее',0
ru_ins_go db 'Установить',0
ru_ins_leave db 'Закрыть',0
ru_ins_language db 'Язык / L',0
ru_ins_keyboard db 'Раскладка / F7',0
ru_ins_theme db 'Тема / T',0
