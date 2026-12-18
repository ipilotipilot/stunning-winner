; Half-open physical rectangles. The indexed desktop stays free of cursor pixels.
pan_x dd 0
pan_y dd 0
old_x dd 0
old_y dd 0
cursor_under times 192 db 0

present:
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
    mov ecx,12
    mov edx,16
    jmp flush_rect

cursor_show:
    mov eax,[pointer_x]
    mov [old_x],eax
    mov eax,[pointer_y]
    mov [old_y],eax
    mov esi,cursor_shape
    jmp cursor_blit
cursor_hide:
    xor esi,esi
cursor_blit:
    mov ebx,[old_y]
    mov edi,cursor_under
    mov ebp,16
.row:
    cmp ebx,[canvas_h]
    jae .done
    mov edx,[old_x]
    mov eax,ebx
    imul eax,[canvas_w]
    add eax,FRAME
    mov ecx,12
.pixel:
    cmp edx,[canvas_w]
    jae .advance
    test esi,esi
    jz .restore
    mov r8b,[rax+rdx]
    mov [rdi],r8b
    cmp byte [rsi],'.'
    je .advance
    cmp byte [rsi],'X'
    sete [rax+rdx]
    jmp .advance
.restore:
    mov r8b,[rdi]
    mov [rax+rdx],r8b
.advance:
    test esi,esi
    jz .skip
    inc esi
.skip:
    inc edi
    inc edx
    loop .pixel
    inc ebx
    dec ebp
    jnz .row
.done:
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
