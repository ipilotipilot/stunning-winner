; Панель, пейзаж и Dock. Отрисовка идёт от дальних слоёв к ближним.
render:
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
    TEXT 36, 7, menu_name, C_INK
    movzx ebx, byte [active]
    cmp bl, NONE
    je .clock
    shl ebx, 2
    mov esi, [titles+ebx]
    mov eax, 98
    mov ebx, 7
    call draw_text
.clock:
    mov eax,[extra_x]
    mov [origin_x],eax
    TEXT 444, 7, title_settings, C_ACCENT
    RECT 524, 5, 1, 16, C_LINE
    TEXT 540, 7, language_english, C_MUTED
    cmp byte [russian], 0
    je .time
    RECT 537, 4, 23, 18, C_BLUE
    TEXT 540, 7, language_russian, C_ACCENT
.time:
    TEXT 584, 7, clock_text, C_INK
    mov dword [origin_x],0
    mov esi, [startup_error]
    test esi, esi
    jz .dock
    mov eax, 240
    mov ebx, 7
    mov edi, C_RED
    call draw_text
.dock:
    mov eax,[center_x]
    mov [origin_x],eax
    mov eax,[extra_y]
    mov [origin_y],eax
    RECT 154, 407, 332, 66, C_SHADOW
    RECT 152, 404, 336, 66, C_PAPER
    RECT 149, 407, 342, 60, C_PAPER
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
    RECT -18, -4, 72, 62, C_BLUE
.normal:
    call draw_icon
    mov ebx, ebp
    shl ebx, 2
    mov esi, [dock_names+ebx]
    mov eax, [dock_offsets+ebx]
    mov ebx, 40
    mov edi, C_INK
    call draw_text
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
    movzx edi, byte [icon_colors+ebp]
    mov eax, 2
    xor ebx, ebx
    mov ecx, 32
    mov edx, 36
    call fill_rect
    xor eax, eax
    mov ebx, 2
    mov ecx, 36
    mov edx, 32
    call fill_rect
    cmp ebp, APP_EDITOR
    je .editor
    cmp ebp, APP_TERM
    je .terminal
    cmp ebp, APP_ABOUT
    je .about
    RECT 5, 8, 12, 7, C_YELLOW
    RECT 5, 11, 26, 16, C_YELLOW
    RECT 5, 14, 26, 13, C_WHITE
    ret
.editor:
    RECT 8, 5, 20, 26, C_WHITE
    RECT 11, 10, 14, 2, C_ACCENT
    RECT 11, 15, 14, 2, C_LAKE
    RECT 11, 20, 14, 2, C_LAKE
    RECT 11, 25, 8, 2, C_LAKE
    ret
.terminal:
    mov eax, 7
    mov ebx, 10
    mov ecx, 14
    mov edx, 17
    mov edi, C_AQUA
    call draw_line
    inc eax
    inc ecx
    call draw_line
    mov ebx, 24
    call draw_line
    dec eax
    dec ecx
    call draw_line
    RECT 18, 23, 11, 2, C_WHITE
    ret
.about:
    RECT 16, 6, 5, 5, C_WHITE
    RECT 13, 14, 8, 3, C_WHITE
    RECT 16, 14, 5, 14, C_WHITE
    RECT 12, 26, 13, 3, C_WHITE
    ret

draw_menu:
    mov eax, [menu_x]
    mov [origin_x], eax
    mov eax, [menu_y]
    mov [origin_y], eax
    RECT 3, 3, 178, 112, C_SHADOW
    RECT 0, 0, 178, 112, C_WHITE
    TEXT 12, 8, title_about, C_INK
    TEXT 12, 36, title_settings, C_INK
    TEXT 146, 8, shortcut_about, C_MUTED
    TEXT 146, 36, shortcut_settings, C_MUTED
    RECT 8, 55, 162, 1, C_LINE
    TEXT 12, 64, menu_restart, C_INK
    TEXT 12, 92, menu_halt, C_INK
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
dock_offsets dd -2,-6,-14,-2
dock_names dd title_files,dock_editor,title_term,dock_about
titles dd title_files,title_editor,title_term,title_about,title_settings
title_settings db 'Settings',0
language_english db 'EN',0
language_russian db 'RU',0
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
