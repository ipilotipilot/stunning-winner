; В списке только режимы, прошедшие проверку драйвера.
%define MODE_ROWS 9
settings_open:
    mov byte [p4_settings_page],0
    mov eax, [current_mode]
    jmp settings_select

settings_select:
    test eax, eax
    jns .limit
    xor eax, eax
.limit:
    cmp eax, [mode_count]
    jb .ok
    mov eax, [mode_count]
    dec eax
.ok:
    mov [mode_choice], eax
    cmp eax, [mode_top]
    jb .top
    sub eax, MODE_ROWS-1
    cmp eax, [mode_top]
    jle .done
.top:
    mov [mode_top], eax
.done:
    ret

; AX = индекс доступного режима -> строка в mode_text.
mode_format:
    pusha
    mov ebp,[mode_table+rax*4]
    mov edi, mode_text
    movzx eax, word [rbp+2]
    call decimal
    mov al, 'x'
    stosb
    movzx eax, word [rbp+4]
    call decimal
    mov al, ' '
    stosb
    stosb
    movzx eax, byte [rbp+8]
    call decimal
    mov esi, mode_unit
    call append_string
    popa
    ret

settings_draw:
    cmp byte [p4_settings_page],2
    je p5_options_draw
    cmp byte [p4_settings_page],1
    je p4_input_draw
    RECT 0, 0, 480, 304, C_PAPER
    UI_TEXT 14, 11, mode_now, C_MUTED
    mov eax, [current_mode]
    call mode_format
    UI_TEXT 102, 11, mode_text, C_INK
    BUTTON 233, 5, 96, p4_recommended
    BUTTON 340, 5, 126, mode_reset
    RECT 12, 34, 388, 181, C_WHITE
    xor ebp, ebp
.rows:
    mov eax, [mode_top]
    add eax, ebp
    cmp eax, [mode_count]
    jae .actions
    call mode_format
    imul ebx, ebp, 20
    add ebx, 34
    cmp eax, [mode_choice]
    jne .label
    push rax
    mov eax, 12
    mov ecx, 388
    mov edx, 20
    mov edi, C_BLUE
    call fill_rect
    pop rax
.label:
    add ebx, 4
    cmp eax, [current_mode]
    jne .entry
    mov eax, 280
    mov esi, mode_active
    mov edi, C_GREEN
    call draw_ui_text
.entry:
    mov eax, 22
    mov edi, C_INK
    mov esi, mode_text
    call draw_ui_text
    inc ebp
    cmp ebp, MODE_ROWS
    jb .rows
.actions:
    BUTTON 408, 34, 58, mode_prev
    BUTTON 408, 192, 58, mode_next
    BUTTON 14,222,142,p5_preferences
    BUTTON 162,222,175,p5_rec_button
    BUTTON 362, 222, 104, mode_test
    RECT 12, 254, 456, 1, C_LINE
    mov esi,theme_light
    cmp byte [dark_mode],0
    je .appearance
    mov esi,theme_dark
.appearance:
    mov eax,14
    mov ebx,266
    mov ecx,164
    call draw_button
    mov eax,[ui_scale]
    mov esi,[scale_labels+rax*4-16]
    mov eax,192
    mov ebx,266
    mov ecx,156
    call draw_button
    BUTTON 354,266,118,p4_k_title
    ret

settings_click:
    cmp byte [p4_settings_page],2
    je p5_options_click
    cmp byte [p4_settings_page],1
    je p4_input_click
    cmp ebx, 31
    jae .list
    cmp eax, 340
    jae display_safe
    cmp eax,233
    jb .done
    cmp eax,329
    jb p4_recommend
    ret
.list:
    cmp ebx, 34
    jb .done
    cmp ebx, 215
    jae .bottom
    cmp eax, 405
    jb .select
    cmp ebx, 56
    jb settings_previous
    cmp ebx, 192
    jae settings_next
    ret
.select:
    mov eax, ebx
    sub eax, 34
    xor edx, edx
    mov ecx, 20
    div ecx
    add eax, [mode_top]
    jmp settings_select
.bottom:
    cmp ebx,266
    jb .test
    cmp ebx,288
    jae .done
    cmp eax,14
    jb .done
    cmp eax,178
    jb toggle_theme
    cmp eax,192
    jb .done
    cmp eax,348
    jb toggle_scale
    cmp eax,354
    jae p4_open_input_settings
    ret
.test:
    cmp ebx,222
    jb .done
    cmp ebx,245
    jae .done
    cmp eax,14
    jb .done
    cmp eax,156
    jb p5_options_open
    cmp eax,162
    jb .done
    cmp eax,337
    jb p5_apply_scale
    cmp eax,362
    jb .done
    cmp ebx,245
    jb display_preview
.done:
    ret

settings_key:
    cmp byte [p4_settings_page],2
    je p5_options_key
    cmp byte [p4_settings_page],1
    je p4_input_key
    cmp al,'d'
    je p5_options_open
    cmp al,'a'
    je p5_apply_scale
    cmp ah,0x25
    je p4_open_input_settings
    cmp al, 't'
    je toggle_theme
    cmp al, 13
    je display_preview
    cmp ah, 0x49
    je settings_previous
    cmp ah, 0x51
    je settings_next
    mov ebx, [mode_choice]
    cmp ah, 0x47
    je .home
    cmp ah, 0x4F
    je .end
    cmp ah, 0x48
    je .up
    cmp ah, 0x50
    jne .done
    inc ebx
    jmp .select
.up:
    dec ebx
    jmp .select
.home:
    xor ebx, ebx
    jmp .select
.end:
    mov ebx, [mode_count]
.select:
    mov eax, ebx
    jmp settings_select
.done:
    ret

settings_previous:
    mov eax, [mode_choice]
    sub eax, MODE_ROWS
    jmp settings_select
settings_next:
    mov eax, [mode_choice]
    add eax, MODE_ROWS
    jmp settings_select

display_preview:
    mov eax,[ui_scale]
    mov [previous_scale],eax
    mov eax, [current_mode]
    mov [previous_mode], eax
    mov eax, [mode_choice]
    call video_set
    jc display_undo
    cmp byte [p5_auto],0
    je .scale_done
    call p5_recommend_scale
    mov [ui_scale],eax
    call layout
.scale_done:
    mov eax, [seconds]
    add eax, 15
    mov [mode_deadline], eax
    mov byte [previewing], 1
    mov byte [preview_time], 15
    LOG msg_test
    jmp log_mode
display_undo:
    mov eax,[previous_scale]
    mov [ui_scale],eax
    mov eax, [previous_mode]
    call video_set
    jc display_safe
    LOG msg_undo
    jmp display_finish
display_safe:
    mov eax, [safe_mode]
    call video_set
    jc video_failed
    call dp_save
    LOG msg_safe
    jmp display_finish
display_keep:
    call dp_save
    LOG msg_keep
display_finish:
    call frame_commit
    mov byte [previewing], 0
    mov byte [redraw], 1
    call settings_open
log_mode:
    mov eax, [current_mode]
    call mode_format
    LOG mode_text
    ret

display_poll:
    call p5_layer_reap
    call p5_anim_poll
    cmp byte [previewing], 0
    je .done
    mov eax, [mode_deadline]
    sub eax, [seconds]
    jle display_undo
    cmp al, [preview_time]
    je .done
    mov [preview_time], al
    mov byte [redraw], 1
.done:
    ret

preview_key:
    cmp al, 13
    je display_keep
    cmp al, 27
    je display_undo
    ret
preview_click:
    sub eax,[center_x]
    sub ebx,[center_y]
    sub ebx, 246
    cmp ebx, 22
    jae .done
    sub eax, 200
    cmp eax, 110
    jb display_keep
    sub eax, 130
    cmp eax, 110
    jb display_undo
.done:
    ret
preview_draw:
    mov eax,[center_x]
    mov [origin_x],eax
    mov eax,[center_y]
    mov [origin_y],eax
    RECT 176, 202, 288, 84, C_SHADOW
    RECT 174, 200, 288, 84, C_WHITE
    UI_TEXT 193, 217, mode_question, C_INK
    movzx eax, byte [preview_time]
    mov edi, time_left
    call u16_to_str
    UI_TEXT 422, 217, time_left, C_ACCENT
    BUTTON 200, 246, 110, keep_label
    BUTTON 330, 246, 110, undo_label
    mov dword [origin_x],0
    mov dword [origin_y],0
    ret

mode_top dd 0
mode_choice dd 0
previous_mode dd 0
previous_scale dd 4
previewing db 0
preview_time db 0
mode_deadline dd 0
time_left times 4 db 0
mode_text times 32 db 0
mode_unit db ' bpp',0
mode_now db 'Current',0
mode_active db 'Active',0
mode_reset db 'F12  Restore',0
mode_hint db 'Select a mode and press Enter to test.',0
mode_prev db 'PgUp',0
mode_next db 'PgDn',0
mode_test db 'Test mode',0
theme_light db 'Appearance: Light',0
theme_dark db 'Appearance: Dark',0
scale_labels dd scale_100,scale_125,scale_150,scale_175,scale_200
scale_100 db 'F11   100%',0
scale_125 db 'F11   125%',0
scale_150 db 'F11   150%',0
scale_175 db 'F11   175%',0
scale_200 db 'F11   200%',0
lang_en db 'English',0
lang_ru db 'Русский',0
mode_question db 'Keep display mode?  Undo in',0
keep_label db 'Enter  Keep',0
undo_label db 'Esc  Undo',0
msg_test db 'Display test',0
msg_undo db 'Display reverted',0
msg_keep db 'Display confirmed',0
msg_safe db 'Display restored',0

%include "apps/display_prefs_p4.asm"

%include "apps/input_panel_p4.asm"
