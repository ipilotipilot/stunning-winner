; All drawing uses native pixels. Logical UI units are scaled only by explicit F11.
origin_x dd 0
origin_y dd 0
draw_pixel:
    push rcx
    push rdx
    mov ecx, 1
    mov edx, 1
    call fill_rect
    pop rdx
    pop rcx
    ret

; CX,DX = ширина и высота. Отсекаем правый и нижний края.
fill_rect:
    pusha
    add eax,[origin_x]
    add ebx,[origin_y]
    test eax,eax
    jns .left
    add ecx,eax
    xor eax,eax
.left:
    test ebx,ebx
    jns .top
    add edx,ebx
    xor ebx,ebx
.top:
    test ecx,ecx
    jle .done
    test edx,edx
    jle .done
    mov r8d,[desk_w]
    sub r8d,eax
    jbe .done
    cmp ecx,r8d
    cmova ecx,r8d
    mov r8d,[desk_h]
    sub r8d,ebx
    jbe .done
    cmp edx,r8d
    cmova edx,r8d
    mov r8d,[ui_scale]
    imul eax,r8d
    imul ebx,r8d
    imul ecx,r8d
    imul edx,r8d
    imul ebx,[canvas_w]
    add ebx,eax
    add ebx,FRAME
    mov eax,edi
    mov ebp,ecx
.row:
    mov edi,ebx
    mov ecx,ebp
    rep stosb
    add ebx,[canvas_w]
    dec edx
    jnz .row
.done:
    popa
    ret

; Линия Брезенхема из AX,BX в CX,DX. Используется для значков.
draw_line:
    pusha
    mov esi, ecx
    sub esi, eax
    mov dword [.sx], 1
    jns .right
    neg esi
    neg dword [.sx]
.right:
    mov ebp, edx
    sub ebp, ebx
    mov dword [.sy], 1
    jns .down
    neg ebp
    neg dword [.sy]
.down:
    neg ebp
    mov [.error], esi
    add [.error], ebp
.loop:
    call draw_pixel
    cmp eax, ecx
    jne .step
    cmp ebx, edx
    je .done
.step:
    push rdx
    mov edx, [.error]
    shl edx, 1
    cmp edx, ebp
    jl .no_x
    add [.error], ebp
    add eax, [.sx]
.no_x:
    cmp edx, esi
    jg .no_y
    add [.error], esi
    add ebx, [.sy]
.no_y:
    pop rdx
    jmp .loop
.done:
    popa
    ret
.sx dd 0
.sy dd 0
.error dd 0

draw_text:
    push rcx
    mov ecx, -1
    call draw_text_n
    pop rcx
    ret
draw_text_n:
    pusha
    jecxz .done
.next:
    call utf8_next
    test dl, dl
    jz .done
    call draw_char
    add eax, 8
    loop .next
.done:
    popa
    ret

draw_char:
    cmp dl,32
    jbe .skip
    pusha
    add eax,[origin_x]
    add ebx,[origin_y]
    mov ecx,[desk_w]
    sub ecx,8
    cmp eax,ecx
    ja .done
    mov ecx,[desk_h]
    sub ecx,12
    cmp ebx,ecx
    ja .done
    movzx esi, dl
    cmp dl, 126
    jbe .ascii
    cmp dl, 128
    jb .unknown
    cmp dl, 175
    jbe .russian
    cmp dl, 224
    jb .unknown
    cmp dl, 241
    ja .unknown
    sub esi, 48
.russian:
    sub esi, 128
    imul esi, 10
    add esi, font_ru
    jmp .glyph
.unknown:
    mov esi, '?'
.ascii:
    sub esi, 32
    imul esi, 10
    add esi, font
.glyph:
    mov r8d,[canvas_w]
    inc ebx
    inc eax
    imul ebx,r8d
    add ebx,eax
    imul ebx,[ui_scale]
    add ebx,FRAME
    mov edx,10
    cmp dword [ui_scale],2
    je .double
.row:
    lodsb
    mov ecx,6
    mov ebp,ebx
.bit:
    test al,32
    jz .blank
    mov [rbp],dil
.blank:
    shl al,1
    inc ebp
    loop .bit
    add ebx,r8d
    dec edx
    jnz .row
    jmp .done
.double:
    imul edi,257
.row2:
    lodsb
    mov ecx,6
    mov ebp,ebx
.bit2:
    test al,32
    jz .blank2
    mov [rbp],di
    mov [rbp+r8],di
.blank2:
    shl al,1
    add ebp,2
    loop .bit2
    lea ebx,[rbx+r8*2]
    dec edx
    jnz .row2
.done:
    popa
.skip:
    ret

draw_button:
    pusha
    mov edi, C_LINE
    mov edx, 22
    call fill_rect
    inc eax
    inc ebx
    sub ecx, 2
    mov edx, 20
    mov edi, C_WHITE
    call fill_rect
    push rcx
    call ui_text_width
    mov ebp, ecx
    pop rcx
    sub ecx, ebp
    jnc .fits
    xor ecx, ecx
.fits:
    shr ecx, 1
    add eax, ecx
    add ebx, 4
    mov edi, C_INK
    call draw_ui_text
    popa
    ret
%include "graphics/path.asm"
