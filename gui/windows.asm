; Recalculate client areas, positions and input transforms at mode or scale changes.
layout:
    mov eax,[screen_w]
    cmp eax,1280
    jb .normal
    cmp dword [screen_h],960
    jae .size
.normal:
    mov dword [ui_scale],1
.size:
    mov ecx,[ui_scale]
    dec ecx
    mov eax,[pointer_x]
    shr eax,cl
    mov [mouse_x],eax
    mov eax,[pointer_y]
    shr eax,cl
    mov [mouse_y],eax
    mov eax,[canvas_w]
    shr eax,cl
    mov [desk_w],eax
    mov ebx,eax
    sub ebx,640
    mov [extra_x],ebx
    shr ebx,1
    mov [center_x],ebx
    mov eax,[canvas_h]
    shr eax,cl
    mov [desk_h],eax
    sub eax,480
    mov [extra_y],eax
    shr eax,1
    mov [center_y],eax
    add eax,332
    add ebx,480
    mov ecx,1024
    cmp ebx,ecx
    cmova ebx,ecx
    mov ecx,800
    cmp eax,ecx
    cmova eax,ecx
    mov ecx,APP_COUNT
.next:
    dec ecx
    cmp ecx,APP_ABOUT
    jb .app
    mov edi,480
    mov esi,332
    jmp .store
.app:
    mov edi,ebx
    mov esi,eax
.store:
    mov [win_w+rcx*4],edi
    mov [win_h+rcx*4],esi
    sub edi,480
    sub esi,332
    sub edi,[extra_x]
    sub esi,[extra_y]
    neg edi
    neg esi
    shr edi,1
    shr esi,1
    add edi,[initial_x+rcx*4]
    add esi,[initial_y+rcx*4]
    mov [win_x+rcx*4],edi
    mov [win_y+rcx*4],esi
    test ecx,ecx
    jnz .next
    mov byte [dragging],NONE
    mov byte [menu_open],0
    mov byte [redraw],1
    ret

toggle_scale:
    cmp dword [screen_w],1280
    jb .unavailable
    cmp dword [screen_h],960
    jb .unavailable
    xor dword [ui_scale],3
    LOG msg_scale
    jmp layout
.unavailable:
    LOG msg_scale_min
    ret

client_w dd 480
client_h dd 304
extra_x dd 0
extra_y dd 0
center_x dd 0
center_y dd 0
initial_x dd 30,80,130,136,80
initial_y dd 35,48,61,50,46
msg_scale db 'UI scale changed',0
msg_scale_min db '2x requires 1280x960',0

; order: от нижнего окна к верхнему. По одному экземпляру каждого приложения.
visible times APP_COUNT db 0
minimized times APP_COUNT db 0
order db 0,1,2,3,4
active db NONE
dragging db NONE
grab_x dd 0
grab_y dd 0
win_x dd 30,80,130,136,80
win_y dd 35,48,61,50,46
win_w times APP_COUNT dd 480
win_h times APP_COUNT dd 332
draw_handlers dd files_draw, editor_draw, term_draw, about_draw, settings_draw
click_handlers dd files_click, editor_click, term_click, no_action, settings_click
key_handlers dd files_key, editor_key, term_key, no_action, settings_key
no_action:
    ret

window_open:
    cmp al, APP_COUNT
    jae no_action
    pusha
    movzx esi, al
    mov byte [visible+esi], 1
    mov byte [minimized+esi], 0
    mov [active], al
    xor ebx, ebx
.find:
    cmp al, [order+ebx]
    je .raise
    inc ebx
    jmp .find
.raise:
    cmp ebx, APP_COUNT-1
    je .top
    mov dl, [order+ebx+1]
    mov [order+ebx], dl
    inc ebx
    jmp .raise
.top:
    mov [order+APP_COUNT-1], al
    cmp al, APP_SETTINGS
    jne .log
    call settings_open
.log:
    shl esi, 2
    mov esi, [titles+esi]
    call serial_log
    popa
    ret

close_active:
    mov al, [active]
    cmp al, APP_EDITOR
    je editor_close
    cmp al, APP_FILES
    jne window_close
    call files_cancel
    mov al, APP_FILES
window_close:
    cmp al, NONE
    je no_action
    pusha
    movzx esi, al
    mov byte [visible+esi], 0
    mov ebx, APP_COUNT-1
.find:
    movzx esi, byte [order+ebx]
    cmp byte [visible+esi], 0
    jne .found
    dec ebx
    jns .find
    mov esi, NONE
.found:
    mov eax, esi
    mov [active], al
    popa
    ret

draw_window:
    mov ebp, esi
    shl ebp, 2
    mov eax, [win_x+ebp]
    mov ebx, [win_y+ebp]
    mov [origin_x], eax
    mov [origin_y], ebx
    mov ecx, [win_w+ebp]
    mov edx, [win_h+ebp]
    add ecx, 2
    add edx, 2
    mov eax, 2
    mov ebx, 3
    mov edi, C_SHADOW
    call fill_rect
    mov eax, -1
    mov ebx, -1
    mov edi, C_LINE
    call fill_rect
    sub ecx, 2
    xor eax, eax
    xor ebx, ebx
    mov edx, 27
    mov edi, C_LIGHT
    movzx esi, byte [active]
    shl esi, 2
    cmp ebp, esi
    jne .header
    mov edi, C_WHITE
.header:
    call fill_rect
    mov esi, [titles+ebp]
    mov eax, 52
    mov ebx, 8
    mov edi, C_INK
    call draw_ui_text
    mov eax,9
    mov ebx,8
    mov esi,v_lamp
    mov edi,C_CORAL
    call vector_path
    mov esi,v_cross
    mov edi,C_INK
    call vector_path
    mov eax,29
    mov esi,v_lamp
    mov edi,C_YELLOW
    call vector_path
    mov esi,v_dash
    mov edi,C_INK
    call vector_path
    add dword [origin_y], 28
    mov eax,[win_w+rbp]
    mov [client_w],eax
    mov eax,[win_h+rbp]
    sub eax,28
    mov [client_h],eax
    mov r11d,[draw_handlers+rbp]
    call r11
    mov dword [origin_x], 0
    mov dword [origin_y], 0
    ret

handle_key:
    cmp ah, 0x86
    je display_safe
    cmp byte [previewing], 0
    jne preview_key
    cmp ah,0x85
    je toggle_scale
    cmp ah, 0x44               ; F10 — меню.
    je toggle_menu
    cmp byte [menu_open], 0
    je .normal
    mov byte [menu_open], 0
    cmp al, 'r'
    je sys_reboot
    cmp al, 'h'
    je sys_halt
    cmp al, 'a'
    je open_about
    cmp al, 's'
    je open_settings
    cmp al, 27
    je no_action
.normal:
    cmp ah, 0x3B
    jb .app
    cmp ah, 0x3F
    ja .other
    mov al, ah
    sub al, 0x3B
    jmp window_open
.other:
    cmp ah, 0x43
    je close_active
    cmp ah, 0x42
    je minimize
    cmp ah, 0x40
    jne .app
    xor ebx, ebx
.cycle:
    movzx esi, byte [order+ebx]
    cmp byte [visible+esi], 0
    jne .switch
    inc ebx
    cmp ebx, APP_COUNT
    jb .cycle
    ret
.switch:
    mov eax, esi
    jmp window_open
.app:
    movzx ebx, byte [active]
    cmp bl, NONE
    je no_action
    shl ebx, 2
    mov r11d,[key_handlers+rbx]
    jmp r11

toggle_menu:
    mov dword [menu_x], 6
    mov dword [menu_y], 28
    xor byte [menu_open], 1
    ret
open_about:
    mov al, APP_ABOUT
    jmp window_open
open_settings:
    mov al, APP_SETTINGS
    jmp window_open
minimize:
    mov al, [active]
    cmp al, NONE
    je no_action
    movzx esi, al
    mov byte [minimized+esi], 1
    jmp window_close

desktop_context:
    mov eax, [mouse_x]
    mov ecx, [desk_w]
    sub ecx,182
    call clamp
    mov [menu_x], eax
    mov eax, [mouse_y]
    mov ecx, [desk_h]
    sub ecx,116
    call clamp
    mov [menu_y], eax
    mov byte [menu_open], 1
    ret

handle_context:
    cmp byte [previewing], 0
    jne no_action
    mov byte [menu_open], 0
    jmp handle_click.windows

handle_click:
    mov eax, [mouse_x]
    mov ebx, [mouse_y]
    cmp byte [previewing], 0
    jne preview_click
    cmp ebx, 27
    jae .popup
    cmp eax, 88
    jb toggle_menu
    mov byte [menu_open], 0
    sub eax,[extra_x]
    jb .miss
    cmp eax, 436
    jb .miss
    cmp eax, 530
    jb open_settings
    cmp eax, 571
    jb toggle_language
    ret
.popup:
    cmp byte [menu_open], 0
    je .dock
    mov byte [menu_open], 0
    sub eax, [menu_x]
    jb .miss
    cmp eax, 178
    jae .miss
    sub ebx, [menu_y]
    jb .miss
    cmp ebx, 28
    jb open_about
    cmp ebx, 56
    jb open_settings
    cmp ebx, 84
    jb sys_reboot
    cmp ebx, 112
    jb sys_halt
.miss:
    ret
.dock:
    sub ebx,[extra_y]
    jb .windows
    sub eax,[center_x]
    jb .windows
    cmp ebx, 404
    jb .windows
    cmp ebx, 470
    jae .miss
    sub eax, 157
    cmp eax, 328
    jae .miss
    xor edx, edx
    mov ecx, 82
    div ecx
    jmp window_open
.windows:
    mov edi, APP_COUNT-1
.check:
    movzx esi, byte [order+edi]
    cmp byte [visible+esi], 0
    je .next
    shl esi, 2
    mov eax, [mouse_x]
    sub eax, [win_x+esi]
    cmp eax, [win_w+esi]
    jae .next
    mov ebx, [mouse_y]
    sub ebx, [win_y+esi]
    cmp ebx, [win_h+esi]
    jb .hit
.next:
    dec edi
    jns .check
    cmp byte [mouse_down], 2
    je desktop_context
    ret
.hit:
    push rax
    mov al, [order+edi]
    cmp al, [active]
    je .raised
    call window_open
.raised:
    pop rax
    cmp byte [mouse_down], 2
    jne .left
    cmp esi, APP_FILES*4
    jne no_action
    sub ebx, 28
    jb no_action
    jmp files_context
.left:
    cmp ebx, 28
    jb .titlebar
    sub ebx, 28
    mov r11d,[click_handlers+rsi]
    jmp r11
.titlebar:
    cmp ebx, 5
    jb .drag
    cmp ebx, 23
    jae .drag
    cmp eax, 6
    jb .drag
    cmp eax, 24
    jb close_active
    cmp eax, 26
    jb .drag
    cmp eax, 44
    jb minimize
.drag:
    mov [grab_x], eax
    mov [grab_y], ebx
    mov eax, esi
    mov [dragging], al
    LOG msg_drag
    ret

drag_window:
    movzx esi, byte [dragging]
    mov eax, [mouse_x]
    sub eax, [grab_x]
    dec eax
    mov ecx, [desk_w]
    sub ecx, 5
    sub ecx, [win_w+esi]
    call clamp
    inc eax
    mov [win_x+esi], eax
    mov eax, [mouse_y]
    sub eax, [grab_y]
    sub eax, 28
    mov ecx, [desk_h]
    sub ecx,109
    sub ecx, [win_h+esi]
    call clamp
    add eax, 28
    mov [win_y+esi], eax
    mov byte [redraw], 1
    ret

msg_drag db 'Window drag',0
