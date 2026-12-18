; Панель, пейзаж и Dock. Отрисовка идёт от дальних слоёв к ближним.
render:
%if STAGE >= 5
    call installer_boot_once
%endif
    call dp_restore_once
    call p4_clip_begin
    call desktop
    xor ebp, ebp
.windows:
    movzx esi, byte [order+ebp]
    cmp byte [visible+esi], 0
    je .next
    push rbp
    call draw_window
    pop rbp
.next:
    inc ebp
    cmp ebp, APP_COUNT
    jb .windows
    cmp byte [menu_open], 0
    je .present
    call draw_menu
.present:
    cmp byte [p4_source_menu],0
    je .no_sources
    call p4_source_draw
.no_sources:
    cmp byte [previewing], 0
    je present
    call preview_draw
    jmp present

desktop:
    RECT 0, 0, [desk_w], [desk_h], C_SKY
    ; Солнце из горизонтальных хорд.
    mov esi, sun_widths
    mov ebx,[extra_y]
    shr ebx,2
    add ebx,84
.sun:
    movzx ecx, byte [esi]
    mov eax,[extra_x]
    imul eax,3
    shr eax,2
    add eax,491
    sub eax, ecx
    shl ecx, 1
    mov edx, 2
    mov edi, C_PAPER
    call fill_rect
    inc esi
    add ebx, 2
    cmp esi, sun_end
    jb .sun
    mov ebx,[center_y]
    add ebx,258
    RECT 0, ebx, [desk_w], [desk_h], C_LAKE
    mov esi, hills
.hill:
    lodsd
    cmp eax,-1
    je .done
    imul eax,[desk_w]
    xor edx,edx
    mov ecx,640
    div ecx
    mov ebx,[rsi]
    mov ecx,[rsi+4]
    add ebx,[center_y]
    cmp ecx,480
    jb .middle
    mov ecx,[desk_h]
    jmp .slope
.middle:
    add ecx,[center_y]
.slope:
    mov edx,[rsi+8]
    mov edi,[rsi+12]
    add esi,16
    call triangle
    jmp .hill
.done:
    RECT 0, 0, [desk_w], 26, C_PAPER
    RECT 0, 26, [desk_w], 1, C_LINE
    call mark
    UI_TEXT 36, 7, menu_name, C_INK
    movzx ebx, byte [active]
    cmp bl, NONE
    je .clock
    shl ebx, 2
    mov esi, [titles+ebx]
%if STAGE >= 5
    cmp ebx,APP_ABOUT*4
    jne .active_title
    cmp byte [installer_open],0
    jne .install_title
    cmp byte [monitor_open],0
    je .active_title
    mov esi,monitor_title
    jmp .active_title
.install_title:
    mov esi,inst_title
.active_title:
%endif
    mov eax, 98
    mov ebx, 7
    call draw_ui_text
.clock:
    mov eax,[extra_x]
    mov [origin_x],eax
    UI_TEXT 444, 7, title_settings, C_ACCENT
    RECT 524, 5, 1, 16, C_LINE
    UI_TEXT 540, 7, language_english, C_MUTED
    cmp byte [russian], 0
    je .time
    RECT 537, 4, 33, 18, C_BLUE
    UI_TEXT 540, 7, language_russian, C_ACCENT
.time:
    UI_TEXT 584, 7, clock_text, C_INK
    mov dword [origin_x],0
    mov esi, [startup_error]
    test esi, esi
    jz .dock
    mov eax, 240
    mov ebx, 7
    mov edi, C_RED
    call draw_ui_text
.dock:
    mov eax,[center_x]
    mov [origin_x],eax
    mov eax,[extra_y]
    mov [origin_y],eax
    mov eax,153
    mov ebx,407
    mov ecx,336
    mov edx,66
    mov edi,C_SHADOW
    call rounded_rect
    sub eax,2
    sub ebx,3
    mov edi,C_PAPER
    call rounded_rect
    xor ebp, ebp
.icons:
    imul eax, ebp, 82
    add eax,[center_x]
    add eax, 180
    mov [origin_x], eax
    mov eax,[extra_y]
    add eax,410
    mov [origin_y],eax
    mov eax, ebp
    cmp al, [active]
    jne .normal
    mov eax,-18
    mov ebx,-4
    mov ecx,72
    mov edx,62
    mov edi,C_BLUE
    call rounded_rect
.normal:
    call draw_icon
    mov ebx, ebp
    shl ebx, 2
    mov esi, [dock_names+ebx]
    call ui_text_width
    mov eax,36
    sub eax,ecx
    sar eax,1
    mov ebx, 40
    mov edi, C_INK
    call draw_ui_text
    cmp byte [visible+ebp], 0
    jne .dot
    cmp byte [minimized+ebp], 0
    je .next
    RECT 14, 54, 8, 2, C_MUTED
    jmp .next
.dot:
    RECT 14, 54, 8, 2, C_ACCENT
.next:
    inc ebp
    cmp ebp, 4
    jb .icons
    xor eax, eax
    mov [origin_x], eax
    mov [origin_y], eax
    ret

; AX вершина X, BX вершина Y, CX основание Y, DX наклон (1 или 2).
triangle:
    pusha
    mov esi, eax
    mov ebp, eax
    add ebp, 1
    push rcx
    mov ecx, edx
    mov edx, 1
.row:
    push rcx
    mov eax, esi
    mov ecx, ebp
    sub ecx, eax
    call fill_rect
    pop rcx
    sub esi, ecx
    jns .right
    xor esi, esi
.right:
    add ebp, ecx
    inc ebx
    pop rax
    push rax
    cmp ebx, eax
    jb .row
    pop rcx
    popa
    ret

mark:
    RECT 10, 5, 18, 16, C_ACCENT
    RECT 12, 4, 14, 18, C_ACCENT
    mov eax, 13
    mov ebx, 16
    mov ecx, 18
    mov edx, 9
    mov edi, C_WHITE
    call draw_line
    mov eax, 23
    call draw_line
    RECT 21, 9, 3, 3, C_AQUA
    ret

draw_icon:
    xor eax,eax
    xor ebx,ebx
    mov esi,v_tile
    movzx edi,byte [icon_colors+rbp]
    call vector_path
    cmp ebp,APP_EDITOR
    je .editor
    cmp ebp,APP_TERM
    je .terminal
    cmp ebp,APP_ABOUT
    je .about
    mov esi,v_folderback
    mov edi,C_YELLOW
    call vector_path
    mov esi,v_folderfront
    mov edi,C_WHITE
    jmp vector_path
.editor:
    mov esi,v_page
    mov edi,C_WHITE
    call vector_path
    mov esi,v_pen
    mov edi,C_ACCENT
    jmp vector_path
.terminal:
    mov esi,v_chevron
    mov edi,C_AQUA
    call vector_path
    mov esi,v_baseline
    jmp .icon_highlight
.about:
    mov esi,v_infodot
    call .icon_highlight
    mov esi,v_info
.icon_highlight:
    mov edi,C_WHITE
    cmp byte [dark_mode],0
    je .paint_highlight
    mov edi,C_INK
.paint_highlight:
    jmp vector_path

draw_menu:
    mov eax, [menu_x]
    mov [origin_x], eax
    mov eax, [menu_y]
    mov [origin_y], eax
    mov eax,3
    mov ebx,3
    mov ecx,178
    mov edx,112
    mov edi,C_SHADOW
    call rounded_rect
    xor eax,eax
    xor ebx,ebx
    mov edi,C_WHITE
    call rounded_rect
    UI_TEXT 12, 8, title_about, C_INK
    UI_TEXT 12, 36, title_settings, C_INK
    UI_TEXT 146, 8, shortcut_about, C_MUTED
    UI_TEXT 146, 36, shortcut_settings, C_MUTED
    RECT 8, 55, 162, 1, C_LINE
    UI_TEXT 12, 64, menu_restart, C_INK
    UI_TEXT 12, 92, menu_halt, C_INK
    mov dword [origin_x], 0
    mov dword [origin_y], 0
    ret

sun_widths db 9,15,19,23,26,28,30,32,34,35,36,37,38,39,39,40,40,40,40,40
           db 40,40,40,40,40,39,39,38,37,36,35,34,32,30,28,26,23,19,15,9
sun_end:
hills:
    dd 372, 168, 258, 2, C_LAKE
    dd 588, 192, 258, 2, C_LAKE
    dd 92, 130, 258, 2, C_LAKE
    dd 212, 184, 332, 2, C_WAVE
    dd 604, 232, 332, 2, C_WAVE
    dd 0, 247, 480, 2, C_DEEP
    dd 639, 292, 480, 2, C_DEEP
    dd -1
icon_colors db C_ACCENT,C_MINT,C_DARK,C_WAVE
dock_names dd title_files,dock_editor,title_term,dock_about
titles dd title_files,title_editor,title_term,title_about,title_settings
title_settings db 'Settings',0
language_english db 'ENG',0
language_russian db 'RUS',0
shortcut_about db 'F4',0
shortcut_settings db 'F5',0
menu_x dd 6
menu_y dd 28
title_files db 'Files',0
dock_editor db 'Editor',0
dock_about db 'About',0
title_editor db 'Text Editor',0
title_term db 'Terminal',0
title_about db 'About MyOS',0
menu_name db 'MyOS',0
menu_restart db 'Restart',0
menu_halt db 'Halt',0
menu_open db 0
