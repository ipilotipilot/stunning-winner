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
    ; Transform both edges, not the width alone, so adjacent rectangles
    ; share their raster boundary at 125%, 150% and 175%.
    mov r8d,[ui_scale]
    add ecx,eax
    cmp ecx,[desk_w]
    jne .right_scaled
    mov ecx,[canvas_w]
    jmp .scale_x
.right_scaled:
    imul ecx,r8d
    shr ecx,2
.scale_x:
    imul eax,r8d
    shr eax,2
    sub ecx,eax
    add edx,ebx
    cmp edx,[desk_h]
    jne .bottom_scaled
    mov edx,[canvas_h]
    jmp .scale_y
.bottom_scaled:
    imul edx,r8d
    shr edx,2
.scale_y:
    imul ebx,r8d
    shr ebx,2
    sub edx,ebx
    cmp byte [p4_clip],0
    je .clipped
    add ecx,eax
    cmp ecx,[p4_right]
    cmova ecx,[p4_right]
    cmp eax,[p4_left]
    cmovb eax,[p4_left]
    sub ecx,eax
    jbe .done
    add edx,ebx
    cmp edx,[p4_bottom]
    cmova edx,[p4_bottom]
    cmp ebx,[p4_top]
    cmovb ebx,[p4_top]
    sub edx,ebx
    jbe .done
.clipped:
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

; Eight-pixel-radius rounded fill. 16x16 design-pixel quadrants are
; represented by explicit contours; straight spans remain fast fills.
; EAX, EBX, ECX, EDX, EDI match fill_rect; width and height at least 16.
rounded_rect:
    pusha
    cmp ecx,16
    jb .flat
    cmp edx,16
    jb .flat
    mov r12d,eax
    mov r13d,ebx
    mov r14d,ecx
    mov r15d,edx
    add eax,8
    sub ecx,16
    call fill_rect
    mov eax,r12d
    add ebx,8
    mov ecx,8
    sub edx,16
    call fill_rect
    lea eax,[r12+r14-8]
    call fill_rect
    mov eax,r12d
    mov ebx,r13d
    mov esi,v_round_tl
    call vector_path
    lea eax,[r12+r14-8]
    mov esi,v_round_tr
    call vector_path
    lea ebx,[r13+r15-8]
    mov esi,v_round_br
    call vector_path
    mov eax,r12d
    mov esi,v_round_bl
    call vector_path
    popa
    ret
.flat:
    call fill_rect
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

; Fixed advance remains 8 design pixels and rows remain 12; character
; geometry uses the same scalable outlines as proportional chrome.
draw_char:
    cmp dl,32
    jbe .skip
    push rsi
    push rdx
    movzx esi,dl
    mov esi,[harbor_table+rsi*4-128]
    test esi,esi
    jnz .glyph
    mov esi,[harbor_table+(63-32)*4]
.glyph:
    call vector_glyph_path
    pop rdx
    pop rsi
.skip:
    ret

draw_button:
    pusha
    mov edi, C_LINE
    mov edx, 22
    call rounded_rect
    inc eax
    inc ebx
    sub ecx, 2
    mov edx, 20
    mov edi, C_WHITE
    call rounded_rect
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
