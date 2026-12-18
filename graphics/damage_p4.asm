; Event-driven damage compositor. When a pointer batch contains only a drag,
; rebuild the union of the previous and current window extents (including its
; border and shadow). Other events/pan/preview request a conventional full pass.
; No idle frame pump and no full-frame scratch allocations, including at 4K.
p4_drag_mark:
    cmp byte [redraw],0
    jne .done                        ; preserve earliest bounds across coalesced input
    cmp byte [previewing],0
    jne .done
    mov eax,[canvas_w]
    cmp eax,[screen_w]
    jne .done
    mov eax,[canvas_h]
    cmp eax,[screen_h]
    jne .done
    mov eax,[win_x+rsi]
    sub eax,2
    mov [p4_left],eax
    add eax,[win_w+rsi]
    add eax,8
    mov [p4_right],eax
    mov eax,[win_y+rsi]
    sub eax,2
    mov [p4_top],eax
    add eax,[win_h+rsi]
    add eax,8
    mov [p4_bottom],eax
    mov al,[russian]
    mov [p4_layout_flag],al
    mov byte [p4_motion_only],1
.done:
    ret

p4_clip_begin:
    mov byte [p4_clip],0
    cmp byte [p4_motion_only],0
    je .done
    mov byte [p4_motion_only],0
    movzx esi,byte [dragging]
    cmp esi,NONE
    je .done
    mov al,[russian]
    cmp al,[p4_layout_flag]
    jne .done
    mov eax,[win_x+rsi]
    sub eax,2
    mov ebx,eax
    cmp eax,[p4_left]
    cmovg eax,[p4_left]
    mov edx,[ui_scale]
    xor ecx,ecx
    imul eax,edx
    sar eax,2
    cmp eax,ecx
    cmovl eax,ecx
    mov [p4_left],eax
    add ebx,[win_w+rsi]
    add ebx,8
    cmp ebx,[p4_right]
    cmovl ebx,[p4_right]
    imul ebx,edx
    add ebx,3
    shr ebx,2
    cmp ebx,[canvas_w]
    cmova ebx,[canvas_w]
    mov [p4_right],ebx
    mov eax,[win_y+rsi]
    sub eax,2
    mov ebx,eax
    cmp eax,[p4_top]
    cmovg eax,[p4_top]
    imul eax,edx
    sar eax,2
    cmp eax,ecx
    cmovl eax,ecx
    mov [p4_top],eax
    add ebx,[win_h+rsi]
    add ebx,8
    cmp ebx,[p4_bottom]
    cmovl ebx,[p4_bottom]
    imul ebx,edx
    add ebx,3
    shr ebx,2
    cmp ebx,[canvas_h]
    cmova ebx,[canvas_h]
    mov [p4_bottom],ebx
    mov byte [p4_clip],1
.done:
    ret

p4_present_damage:
    mov byte [p4_clip],0             ; pointer can cross outside the scene damage
    mov eax,[p4_left]
    mov ebx,[p4_top]
    mov ecx,[p4_right]
    mov edx,[p4_bottom]
    sub ecx,eax
    sub edx,ebx
    call flush_rect
    call cursor_flush                ; restore old software cursor on scanout
    call cursor_show
    call cursor_flush
    call cursor_hide
    inc dword [p4_present_count]     ; diagnostic, increment only after completed blit
    ret

p4_layout_flag db 0
p4_motion_only db 0
p4_clip db 0
align 4
p4_left dd 0
p4_top dd 0
p4_right dd 0
p4_bottom dd 0
p4_present_count dd 0
