; Input-source settings belong to the desktop, independent of editor/terminal.
; The keyboard driver's P4 entry points own persistence of layout and shortcuts.
p4_open_input_settings:
    mov al,APP_SETTINGS
    call window_open
    mov byte [p4_settings_page],1
    ret
p4_input_draw:
    RECT 0,0,480,304,C_PAPER
    RECT 0,0,480,42,C_LIGHT
    UI_TEXT 12,15,p4_k_title,C_INK
    BUTTON 347,10,120,p4_k_back
    UI_TEXT 16,60,p4_k_source,C_MUTED
    mov esi,p4_english
    cmp byte [russian],0
    je .source
    mov esi,p4_russian
.source:
    mov eax,192
    mov ebx,51
    mov ecx,275
    call draw_button
%ifdef P4_INPUT_PREFS
    UI_TEXT 16,103,p4_k_accel,C_MUTED
    movzx eax,byte [input_shortcuts]
    and eax,3
    mov esi,[p4_shortcut_list+rax*4]
    mov eax,192
    mov ebx,94
    mov ecx,275
    call draw_button
    UI_TEXT 16,146,p4_k_gain,C_MUTED
    movzx eax,byte [input_pointer_gain]
    cmp eax,3
    ja .no_pointer
    mov esi,[p4_gain_list+rax*4]
    mov eax,192
    mov ebx,137
    mov ecx,275
    call draw_button
.no_pointer:
%endif
    UI_TEXT 16,205,p4_k_info,C_MUTED
    UI_TEXT 16,228,p4_k_info2,C_MUTED
    ret
p4_input_key:
    cmp al,27
    je p4_input_back
    cmp ah,0x26                    ; L by physical key, whichever layout is active
    je toggle_language
%ifdef P4_INPUT_PREFS
    cmp ah,0x1f
    je input_cycle_shortcuts
    cmp ah,0x19
    je input_cycle_pointer
%endif
    ret
p4_input_click:
    cmp ebx,10
    jb .done
    cmp ebx,32
    jae .fields
    cmp eax,347
    jb .done
    cmp eax,467
    jb p4_input_back
    ret
.fields:
    cmp eax,192
    jb .done
    cmp eax,467
    jae .done
    sub ebx,51
    cmp ebx,22
    jb toggle_language
%ifdef P4_INPUT_PREFS
    sub ebx,43
    cmp ebx,22
    jb input_cycle_shortcuts
    sub ebx,43
    cmp ebx,22
    jb input_cycle_pointer
%endif
.done:
    ret
p4_input_back:
    mov byte [p4_settings_page],0
    ret

p4_source_toggle:
    xor byte [p4_source_menu],1
    mov byte [menu_open],0
    ret
p4_source_draw:
    mov eax,[extra_x]
    mov [origin_x],eax
    RECT 421,27,207,96,C_SHADOW
    RECT 420,26,207,96,C_WHITE
    UI_TEXT 433,35,p4_english,C_INK
    UI_TEXT 433,64,p4_russian,C_INK
    UI_TEXT 433,94,p4_k_title,C_ACCENT
    mov ebx,37
    cmp byte [russian],0
    je .mark
    add ebx,29
.mark:
    RECT 611,ebx,6,6,C_ACCENT
    mov dword [origin_x],0
    ret
p4_source_pick:
    ; EAX, EBX desktop coordinates. CF set: consumed by the popup.
    mov byte [p4_source_menu],0
    sub eax,[extra_x]
    sub eax,420
    cmp eax,207
    jae .miss
    sub ebx,26
    cmp ebx,96
    jae .miss
    cmp ebx,30
    jb .english
    cmp ebx,60
    jae .settings
    cmp byte [russian],0
    jne .done
    jmp .change
.english:
    cmp byte [russian],0
    je .done
.change:
    call toggle_language
.done:
    stc
    ret
.settings:
    call p4_open_input_settings
    jmp .done
.miss:
    clc
    ret

p4_recommend:
    ; A conservative 4:3 32bpp choice, subject to *real* mode inventory.
    ; Only select; testing and explicit confirmation still follow normal UI.
    xor ecx,ecx
.find:
    cmp ecx,[mode_count]
    jae .done
    mov esi,[mode_table+rcx*4]
    cmp dword [rsi+2],(768<<16)|1024
    jne .next
    cmp byte [rsi+8],32
    je .found
.next:
    inc ecx
    jmp .find
.found:
    mov eax,ecx
    jmp settings_select
.done:
    ret

p4_settings_page db 0
p4_source_menu db 0
p4_k_title db 'Keyboard & Pointer',0
p4_k_back db 'Back to Display',0
p4_k_source db 'Input source (L)',0
p4_k_accel db 'Switch shortcuts (S)',0
p4_k_gain db 'Pointer speed (P)',0
p4_k_info db 'Desktop language: English',0
p4_k_info2 db 'Input source changes what you type, not system labels.',0
p4_english db 'English (US)',0
p4_russian db 'Russian / Русская',0
p4_shortcut_list dd p4_s_none,p4_s_win,p4_s_alt,p4_s_both
p4_s_none db 'F7 only',0
p4_s_win db 'Win+Space',0
p4_s_alt db 'Alt+Shift',0
p4_s_both db 'Win+Space and Alt+Shift',0
p4_gain_list dd p4_speed2,p4_speed1,p4_speed2,p4_speed3
p4_speed1 db '50%',0
p4_speed2 db '100%',0
p4_speed3 db '150%',0
p4_recommended db 'Recommend',0
