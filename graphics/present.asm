; Half-open physical rectangles. The indexed desktop stays free of cursor pixels.
pan_x dd 0
pan_y dd 0
old_x dd 0
old_y dd 0
cursor_w dd 13
cursor_h dd 18
cursor_under times 936 db 0       ; 26 * 36 at 200%

present:
    cmp byte [p4_clip],0
    jne p4_present_damage
    mov eax,[pointer_x]
    mov ecx,[screen_w]
    shr ecx,1
    sub eax,ecx
    mov ecx,[canvas_w]
    sub ecx,[screen_w]
    call clamp
    mov [pan_x],eax
    mov eax,[pointer_y]
    mov ecx,[screen_h]
    shr ecx,1
    sub eax,ecx
    mov ecx,[canvas_h]
    sub ecx,[screen_h]
    call clamp
    mov [pan_y],eax
    call cursor_show
    xor eax,eax
    xor ebx,ebx
    mov ecx,[screen_w]
    mov edx,[screen_h]
    call flush_rect
    jmp cursor_hide

move_cursor:
    mov eax,[canvas_w]
    cmp eax,[screen_w]
    jne present
    mov eax,[canvas_h]
    cmp eax,[screen_h]
    jne present
    call cursor_flush
    call cursor_show
    call cursor_flush
    jmp cursor_hide
cursor_flush:
    mov eax,[old_x]
    mov ebx,[old_y]
    mov ecx,[cursor_w]
    mov edx,[cursor_h]
    jmp flush_rect

cursor_show:
    mov eax,[pointer_x]
    mov [old_x],eax
    mov ebx,[pointer_y]
    mov [old_y],ebx
    mov edi,[ui_scale]
    imul ecx,edi,13
    imul edx,edi,18
    add ecx,3
    add edx,3
    shr ecx,2
    shr edx,2
    mov [cursor_w],ecx
    mov [cursor_h],edx
    xor esi,esi
    call cursor_transfer
    mov eax,[old_x]
    mov ebx,[old_y]
    mov esi,cursor_outer
    mov edi,C_WHITE
    call vector_cursor_path
    mov esi,cursor_inner
    mov edi,C_INK
    jmp vector_cursor_path
cursor_hide:
    mov esi,1
; Copy exact rectangle, trimmed to the canvas. FRAME is left cursor-free
; after every flush, including panned low-resolution VGA scanouts.
cursor_transfer:
    mov r9d,[canvas_w]
    sub r9d,[old_x]
    cmp r9d,[cursor_w]
    cmova r9d,[cursor_w]
    mov r10d,[canvas_h]
    sub r10d,[old_y]
    cmp r10d,[cursor_h]
    cmova r10d,[cursor_h]
    mov eax,[old_y]
    imul eax,[canvas_w]
    add eax,[old_x]
    add eax,FRAME
    mov edx,cursor_under
    mov r8d,[canvas_w]
    test esi,esi
    jnz .restore
    mov esi,eax
    mov edi,edx
    mov eax,r8d
    mov r8d,r9d
    jmp .row
.restore:
    mov edi,eax
    mov esi,edx
    mov eax,r9d
.row:
    push rsi
    push rdi
    mov ecx,r9d
    rep movsb
    pop rdi
    pop rsi
    add esi,eax
    add edi,r8d
    dec r10d
    jnz .row
    ret

; EAX,EBX position, ECX,EDX extent. VRAM is mapped separately at LFB.
flush_rect:
    mov esi,[screen_w]
    sub esi,eax
    jbe .done
    cmp ecx,esi
    cmova ecx,esi
    mov esi,[screen_h]
    sub esi,ebx
    jbe .done
    cmp edx,esi
    cmova edx,esi
    mov r8d,ecx
    mov r9d,edx
    mov r10d,[pixel_bytes]
    mov esi,ebx
    add esi,[pan_y]
    imul esi,[canvas_w]
    add esi,eax
    add esi,[pan_x]
    add esi,FRAME
    mov edi,ebx
    imul edi,[pitch]
    imul eax,r10d
    add edi,eax
    add edi,LFB
    mov r11d,native_colors
.row:
    mov ecx,r8d
    push rsi
    push rdi
    cmp r10d,1
    je .indexed
    cmp r10d,2
    je .two
    cmp r10d,3
    je .three
.four:
    movzx eax,byte [rsi]
    inc esi
    mov eax,[r11+rax*4]
    stosd
    dec ecx
    jnz .four
    jmp .advance
.two:
    movzx eax,byte [rsi]
    inc esi
    mov eax,[r11+rax*4]
    stosw
    dec ecx
    jnz .two
    jmp .advance
.three:
    movzx eax,byte [rsi]
    inc esi
    mov eax,[r11+rax*4]
    stosw
    shr eax,16
    stosb
    dec ecx
    jnz .three
    jmp .advance
.indexed:
    shr ecx,2
    rep movsd
    mov ecx,r8d
    and ecx,3
    rep movsb
.advance:
    pop rdi
    pop rsi
    add edi,[pitch]
    add esi,[canvas_w]
    dec r9d
    jnz .row
.done:
    ret

%include "graphics/damage_p4.asm"
