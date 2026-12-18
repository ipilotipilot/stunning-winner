; Recalculate client areas, positions and input transforms at mode or scale changes.
layout:
    call p5_layout_reset
    ; Logical size must always be at least 640x480, including 320x200
    ; pan mode. Clamp scale only when the chosen integer ratio won't fit.
.validate_scale:
    call scale_fits
    jnc .size
    dec dword [ui_scale]
    jmp .validate_scale
.size:
    mov eax,[pointer_x]
    call logical_pointer
    mov [mouse_x],eax
    mov eax,[pointer_y]
    call logical_pointer
    mov [mouse_y],eax
    mov eax,[canvas_w]
    shl eax,2
    xor edx,edx
    div dword [ui_scale]
    mov [desk_w],eax
    mov ebx,eax
    sub ebx,640
    mov [extra_x],ebx
    shr ebx,1
    mov [center_x],ebx
    mov eax,[canvas_h]
    shl eax,2
    xor edx,edx
    div dword [ui_scale]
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
    mov byte [p4_source_menu],0
    mov byte [redraw],1
    ret

; Input must use the exact inverse of a rounded-down raster boundary.
; EAX real pixel -> logical coordinate (puts edge pixels in the right cell).
logical_pointer:
    push rdx
    lea eax,[rax*4+3]
    xor edx,edx
    div dword [ui_scale]
    pop rdx
    ret

scale_fits:
    cmp dword [ui_scale],4
    je .yes
    imul eax,[ui_scale],640
    mov ecx,[screen_w]
    shl ecx,2
    cmp ecx,eax
    jb .no
    imul eax,[ui_scale],480
    mov ecx,[screen_h]
    shl ecx,2
    cmp ecx,eax
    jb .no
.yes:
    clc
    ret
.no:
    stc
    ret

toggle_scale:
    cmp byte [p5_auto],0
    je .manual
    mov byte [p5_auto],0
    call p5_pref_write
.manual:
    mov ebx,[ui_scale]
    inc dword [ui_scale]
    cmp dword [ui_scale],8
    ja .normal_scale
    call scale_fits
    jnc .changed
.normal_scale:
    mov dword [ui_scale],4
    cmp ebx,4
    je .unavailable
.changed:
    call dp_save
    LOG msg_scale
    jmp layout
.unavailable:
    LOG msg_scale_min
    ret

toggle_theme:
    xor byte [dark_mode],1
    call dp_save
    call video_palette
    mov byte [redraw],1
    cmp byte [dark_mode],0
    jne .dark
    LOG msg_light
    ret
.dark:
    LOG msg_dark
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
msg_scale_min db '125% requires 800x600',0
msg_light db 'Appearance: Light',0
msg_dark db 'Appearance: Dark',0

; order: от нижнего окна к верхнему. По одному экземпляру каждого приложения.
visible times APP_COUNT db 0
minimized times APP_COUNT db 0
order db 0,1,2,3,4
active db NONE
dragging db NONE
grab_x dd 0
grab_y dd 0
is_resizing db 0
win_x dd 30,80,130,136,80
win_y dd 35,48,61,50,46
win_w times APP_COUNT dd 480
win_h times APP_COUNT dd 332
draw_handlers dd files_draw, editor_draw, term_draw, about_draw, settings_draw
click_handlers dd files_click, editor_click, term_click, about_click, settings_click
key_handlers dd files_key, editor_key, term_key, about_key, settings_key
no_action:
    ret

window_open:
    cmp al, APP_COUNT
    jae no_action
    pusha
    movzx esi, al
    call p5_restore_start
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
    cmp byte [minimized+esi],0
    jne .hide
    call p5_close_state
.hide:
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
    call rounded_rect
    mov eax, -1
    mov ebx, -1
    mov edi, C_LINE
    call rounded_rect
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
    call rounded_rect
    mov ebx,19
    mov edx,8
    call fill_rect
    mov esi, [titles+ebp]
%if STAGE >= 5
    cmp ebp,APP_ABOUT*4
    jne .window_title
    cmp byte [installer_open],0
    jne .installer_title
    cmp byte [monitor_open],0
    je .window_title
    mov esi,monitor_title
    jmp .window_title
.installer_title:
    mov esi,inst_title
.window_title:
%endif
    mov eax, 72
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
    mov eax,49
    mov esi,v_lamp
    mov edi,C_GREEN
    call vector_path
    mov esi,p5_plus
    mov edi,C_INK
    call vector_path
    add dword [origin_y], 28
    mov eax,[win_w+rbp]
    mov [client_w],eax
    mov eax,[win_h+rbp]
    sub eax,28
    mov [client_h],eax
    call p5_face_restore
    jc .done
    ; Fixed-layout Settings/About still occupy a real full-bounds surface.
    cmp ebp,APP_ABOUT*4
    jb .paint_client
    RECT 0,0,[client_w],[client_h],C_PAPER
.paint_client:
    mov r11d,[draw_handlers+rbp]
    push rbp
    call r11
    pop rbp
    cmp ebp,APP_ABOUT*4
    jae .done
    mov eax,[client_w]
    sub eax,12
    mov ebx,[client_h]
    sub ebx,12
    mov esi,v_resize
    mov edi,C_LINE
    call vector_path
.done:
    mov dword [origin_x], 0
    mov dword [origin_y], 0
    ret

handle_key:
    mov byte [p4_motion_only],0
    cmp ah, 0x86
    je display_safe
    cmp byte [previewing], 0
    jne preview_key
    cmp byte [p4_source_menu],0
    je .no_sources
    mov byte [p4_source_menu],0
    cmp al,27
    je no_action
.no_sources:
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
    call p5_minimize_start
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
    cmp byte [p4_source_menu],0
    je .normal
    push rax
    push rbx
    call p4_source_pick
    pop rbx
    pop rax
    jc .miss
    ; A second click on the indicator closes it instead of reopening it.
    cmp ebx,27
    jae .normal
    mov ecx,eax
    sub ecx,[extra_x]
    sub ecx,530
    cmp ecx,41
    jb .miss
.normal:
    call p5_full_active
    jc .windows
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
    jb p4_source_toggle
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
    call p5_dock_hit
    jc .windows
    jmp p5_dock_open
.windows:
    mov edi, APP_COUNT-1
.check:
    movzx esi, byte [order+edi]
    cmp byte [visible+esi], 0
    je .next
    cmp byte [p5_mode+rsi],2
    jne .vis_scene
    cmp sil,[active]
    jne .next
.vis_scene:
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
    mov ecx,esi
    shr ecx,2
    cmp byte [p5_mode+rcx],0
    jne .client
    cmp esi,APP_ABOUT*4
    jae .client
    mov ecx,[win_h+rsi]
    sub ecx,13
    cmp ebx,ecx
    jb .client
    mov ecx,[win_w+rsi]
    sub ecx,13
    cmp eax,ecx
    jb .client
    sub eax,[win_w+rsi]
    sub ebx,[win_h+rsi]
    mov [grab_x],eax
    mov [grab_y],ebx
    mov eax,esi
    mov [dragging],al
    mov byte [is_resizing],1
    LOG msg_resize
    ret
.client:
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
    cmp eax,46
    jb .drag
    cmp eax,64
    jb p5_fullscreen
.drag:
    call p5_title_click
    jc .no_drag
    mov ecx,esi
    shr ecx,2
    cmp byte [p5_mode+rcx],0
    jne .no_drag
    mov byte [is_resizing],0
    mov byte [p5_back_valid],0
    mov [grab_x], eax
    mov [grab_y], ebx
    mov eax, esi
    mov [dragging], al
    LOG msg_drag
.no_drag:
    ret

drag_window:
    ; Live motion cancels a pending double-click, not a zero-delta button packet.
    mov eax,[mouse_x]
    cmp eax,[p5_last_x]
    jne .moved
    mov eax,[mouse_y]
    cmp eax,[p5_last_y]
    je .check
.moved:
    mov byte [p5_last_title],NONE
.check:
    movzx esi, byte [dragging]
    call p4_drag_mark
    cmp byte [is_resizing],0
    jne resize_window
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

; Keep column layouts viable at 480 units; vertical dimensions can
; shrink. Limit sizes to the work area or 1024x800, whichever is smaller.
resize_window:
    mov eax,[mouse_x]
    sub eax,[win_x+rsi]
    sub eax,[grab_x]
    mov ecx,[desk_w]
    sub ecx,[win_x+rsi]
    sub ecx,5
    mov edx,1024
    cmp ecx,edx
    cmova ecx,edx
    call clamp
    mov ecx,480
    cmp eax,ecx
    cmovb eax,ecx
    mov [win_w+rsi],eax
    mov eax,[mouse_y]
    sub eax,[win_y+rsi]
    sub eax,[grab_y]
    mov ecx,[desk_h]
    sub ecx,[win_y+rsi]
    sub ecx,76
    mov edx,800
    cmp ecx,edx
    cmova ecx,edx
    call clamp
    mov ecx,240
    cmp eax,ecx
    cmovb eax,ecx
    mov [win_h+rsi],eax
    mov byte [redraw],1
    ret

msg_resize db 'Window resize',0
msg_drag db 'Window drag',0

%include "gui/fluid_p5.asm"
