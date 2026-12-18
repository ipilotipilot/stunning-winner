; MyFS3 uses copy-on-write data and alternate CRC-checked metadata tables.
; Never interpret arbitrary files or overwrite an unrelated file at our name.
; 12 bytes: ASCII MD04, LE16 width,height, u8 bpp,scale quarters,theme,reserved.
dp_restore_once:
    cmp byte [dp_checked],0
    jne .done
    mov byte [dp_checked],1
    cmp dword [fs_active],0
    je .done
%if STAGE >= 5
    cmp byte [ins_media],0
    jne .done
%endif
    pusha
    call dp_lookup
    jc .out
    call dp_read
    jc .out
    xor ecx,ecx
.find:
    cmp ecx,[mode_count]
    jae .out
    mov esi,[mode_table+rcx*4]
    mov eax,[rsi+2]
    cmp eax,[dp_old+4]
    jne .next
    mov al,[rsi+8]
    cmp al,[dp_old+8]
    je .apply
.next:
    inc ecx
    jmp .find
.apply:
    movzx eax,byte [dp_old+9]
    mov [ui_scale],eax
    mov al,[dp_old+10]
    mov [dark_mode],al
    mov eax,ecx
    call video_set
    jc .fallback
    LOG dp_read_ok
    call log_mode
    jmp .out
.fallback:
    mov byte [dark_mode],0
    mov dword [ui_scale],4
    mov eax,[safe_mode]
    call video_set
    jc video_failed
.out:
    popa
.done:
    ret

dp_lookup:
    xor eax,eax
    mov esi,dp_path
    jmp fs_lookup
dp_read:
    push rax
    mov edi,dp_old
    mov ecx,12
    call fs_read_large
    jc .bad
    cmp eax,12
    jne .bad
    cmp dword [dp_old],'MD04'
    jne .bad
    cmp byte [dp_old+9],4
    jb .bad
    cmp byte [dp_old+9],8
    ja .bad
    cmp byte [dp_old+10],1
    ja .bad
    cmp byte [dp_old+11],0
    jne .bad
    pop rax
    clc
    ret
.bad:
    pop rax
    stc
    ret
dp_save:
    pusha
    cmp byte [fs_readonly],0
    jne .skip
    cmp dword [fs_active],0
    je .skip
%if STAGE >= 5
    cmp byte [ins_media],0
    jne .skip
%endif
    mov eax,[current_mode]
    mov edi,[mode_table+rax*4]
    mov eax,[rdi+2]
    mov [dp_new+4],eax
    mov al,[rdi+8]
    mov [dp_new+8],al
    mov al,[ui_scale]
    mov [dp_new+9],al
    mov al,[dark_mode]
    mov [dp_new+10],al
    call dp_lookup
    jc .new
    call dp_read
    jc .skip
    mov esi,dp_old
    mov edi,dp_new
    mov ecx,12
    repe cmpsb
    je .done
    call .default
    jne .write
    call fs_remove                ; all default values represented by no file
    jmp .result
.new:
    call .default
    je .done
    xor eax,eax
    mov esi,dp_path
    mov edi,dp_new
    mov ecx,12
    call fs_save_new
    jmp .result
.write:
    mov esi,dp_new
    mov ecx,12
    call fs_write
.result:
    jc .skip
    LOG dp_saved
.done:
    popa
    ret
.default:
    cmp dword [dp_new+4],(480<<16)|640
    jne .ret
    cmp dword [dp_new+8],0x00000408
.ret:
    ret
.skip:
    LOG dp_not_saved
    popa
    ret
dp_checked db 0
dp_path db '/.myos-display.p4',0
dp_old times 13 db 0
dp_new db 'MD04'
       dd 0,0
dp_read_ok db 'P4 display preferences restored',0
dp_saved db 'P4 display preferences saved',0
dp_not_saved db 'P4 display preference not saved (read-only, I/O or name conflict)',0
