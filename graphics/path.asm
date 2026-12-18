; Even/odd filled paths. EAX/EBX: logical position; ESI: unsigned-byte
; [width,height,point-count,x0,y0,...]; EDI: base palette foreground.
; Geometry is transformed into physical sixteenths before coverage.
; Even rows/samples see boundaries at 4 and 12 within each pixel.
vector_path:
    pusha
    mov r10d,4
    jmp vector_common
vector_glyph_path:
    pusha
    mov r10d,1                  ; vertices are quarter logical units
vector_common:
    mov r15d,[ui_scale]         ; quarter-logical scale: 4..8
    add eax,[origin_x]
    add ebx,[origin_y]
    imul eax,r15d
    imul ebx,r15d
    shl eax,2
    shl ebx,2
    jmp vector_raster
; Hotspot in physical pixels regardless of canvas pan or UI origin.
vector_cursor_path:
    pusha
    mov r15d,[ui_scale]
    mov r10d,4
    shl eax,4
    shl ebx,4
vector_raster:
    sub rsp,352
    mov rbp,rsp
    mov r12,rsi
    mov ecx,eax
    and ecx,15
    mov [rbp+296],ecx
    mov edx,ebx
    and edx,15
    mov [rbp+300],edx
    sar eax,4
    sar ebx,4
    mov [rbp],eax
    mov [rbp+4],ebx
    movzx eax,byte [r12]
    imul eax,r15d
    lea eax,[rcx+rax*4+15]
    shr eax,4
    cmp eax,76
    ja .end
    mov [rbp+8],eax
    movzx eax,byte [r12+1]
    imul eax,r15d
    lea eax,[rdx+rax*4+15]
    shr eax,4
    mov [rbp+12],eax
    cmp byte [p4_clip],0
    je .visible
    mov eax,[rbp]
    cmp eax,[p4_right]
    jge .end
    add eax,[rbp+8]
    cmp eax,[p4_left]
    jle .end
    mov eax,[rbp+4]
    cmp eax,[p4_bottom]
    jge .end
    add eax,[rbp+12]
    cmp eax,[p4_top]
    jle .end
.visible:
    mov [rbp+16],edi
    movzx eax,byte [r12+2]
    mov [rbp+24],eax
    ; Coverage cache is theme-independent: only geometric samples are retained.
    ; Target scale and *both* subpixel phases are in the key; no bitmap scaling.
    mov dword [rbp+320],-1
    cmp r10d,1
    jne .no_cache
    cmp dword [rbp+8],20
    ja .no_cache
    cmp dword [rbp+12],25
    ja .no_cache
    mov eax,r12d
    shr eax,2
    mov edx,r12d
    shr edx,7
    xor eax,edx
    mov edx,[rbp+296]
    shl edx,4
    or edx,[rbp+300]
    shl edx,4
    or edx,r15d
    mov ecx,edx
    shr ecx,2
    xor eax,ecx
    and eax,127
    mov [rbp+320],eax
    cmp [p4_mask_glyph+rax*4],r12d
    jne .new_cache
    cmp [p4_mask_phase+rax*4],edx
    je .cache_addr
.new_cache:
    mov [p4_mask_glyph+rax*4],r12d
    mov [p4_mask_phase+rax*4],edx
    mov dword [p4_mask_rows+rax*4],0
.cache_addr:
    shl eax,9
    add eax,p4_mask_bytes
    mov [rbp+324],eax
.no_cache:
    add r12,3
    imul r15d,r10d
    xor r13d,r13d
.row:
    mov eax,[rbp+4]
    add eax,r13d
    cmp eax,[canvas_h]
    jae .next
    cmp byte [p4_clip],0
    je .row_ok
    cmp eax,[p4_top]
    jb .next
    cmp eax,[p4_bottom]
    jae .end
.row_ok:
    imul eax,[canvas_w]
    add eax,FRAME
    mov [rbp+32],eax
    mov eax,[rbp+320]
    cmp eax,-1
    je .miss
    bt [p4_mask_rows+rax*4],r13d
    jnc .miss
    imul esi,r13d,20
    add esi,[rbp+324]
    lea rdi,[rbp+40]
    mov ecx,[rbp+8]
    rep movsb
    jmp .paint_row
.miss:
    lea rdi,[rbp+40]              ; per-pixel coverage, 0..4
    mov ecx,[rbp+8]
    xor eax,eax
    rep stosb
    lea eax,[r13*8+2]
    add eax,eax
    mov [rbp+20],eax              ; first sample row
    call .scan
    add dword [rbp+20],8
    call .scan
    mov eax,[rbp+320]
    cmp eax,-1
    je .paint_row
    imul edi,r13d,20
    add edi,[rbp+324]
    lea rsi,[rbp+40]
    mov ecx,[rbp+8]
    rep movsb
    bts [p4_mask_rows+rax*4],r13d
.paint_row:
    xor r14d,r14d
.column:
    mov eax,[rbp]
    add eax,r14d
    cmp eax,[canvas_w]
    jae .advance
    cmp byte [p4_clip],0
    je .col_ok
    cmp eax,[p4_left]
    jb .advance
    cmp eax,[p4_right]
    jae .advance
.col_ok:
    movzx ecx,byte [rbp+r14+40]
    test ecx,ecx
    jz .advance
    add eax,[rbp+32]
    mov edi,[rbp+16]
    cmp ecx,4
    je .paint
    movzx edx,byte [rax]
    cmp edx,22
    jae .partial
    imul esi,edi,22
    add esi,edx
    lea esi,[rsi+rsi*2]
    mov edx,[active_coverage]
    add edx,esi
    movzx edi,byte [rdx+rcx-1]
    jmp .paint
.partial:                         ; shared subpixel at intersecting shapes
    cmp ecx,2
    jb .advance
.paint:
    mov [rax],dil
.advance:
    inc r14d
    cmp r14d,[rbp+8]
    jb .column
.next:
    inc r13d
    cmp r13d,[rbp+12]
    jb .row
.end:
    add rsp,352
    popa
    ret

; Each crossing toggles the first sample at or to its right. Horizontal
; edges are ignored; top-inclusive/bottom-exclusive avoids double counts.
.scan:
    lea rdi,[rbp+120]
    mov ecx,[rbp+8]
    lea ecx,[rcx*2+1]
    xor eax,eax
    rep stosb
    mov r11d,[rbp+24]
    lea rsi,[r12+r11*2-2]
    mov rdi,r12
.edge:
    movzx r8d,byte [rsi]          ; x0,y0,x1,y1 in quarter pixels
    movzx r9d,byte [rsi+1]
    movzx r10d,byte [rdi]
    movzx ecx,byte [rdi+1]
    imul r8d,r15d
    imul r9d,r15d
    imul r10d,r15d
    imul ecx,r15d
    add r8d,[rbp+296]
    add r10d,[rbp+296]
    add r9d,[rbp+300]
    add ecx,[rbp+300]
    cmp r9d,ecx
    jbe .ordered
    xchg r9d,ecx
    xchg r8d,r10d
.ordered:
    mov eax,[rbp+20]
    cmp eax,r9d
    jb .cont
    cmp eax,ecx
    jae .cont
    sub ecx,r9d                   ; dy > 0
    sub eax,r9d
    sub r10d,r8d
    imul eax,r10d
    imul r8d,ecx
    add eax,r8d                   ; intersection = eax / dy
    ; First j with 4+8j >= intersection: floor((num+4dy-1)/(8dy)).
    lea eax,[rax+rcx*4-1]
    shl ecx,3
    xor edx,edx
    div ecx
    mov ecx,[rbp+8]
    add ecx,ecx
    cmp eax,ecx
    jae .cont
    xor byte [rbp+rax+120],1
.cont:
    mov rsi,rdi
    add rdi,2
    dec r11d
    jnz .edge
    xor eax,eax
    xor ecx,ecx
.fold:
    xor al,[rbp+rcx*2+120]
    add [rbp+rcx+40],al
    xor al,[rbp+rcx*2+121]
    add [rbp+rcx+40],al
    inc ecx
    cmp ecx,[rbp+8]
    jb .fold
    ret

%macro PATH 4-*
%1: db %2,%3,(%0-3)/2
    %rotate 3
    %rep %0-3
        db %1
        %rotate 1
    %endrep
%endmacro

; Original geometric artwork, in local design units. The final edge closes
; implicitly; front pockets, nibs and terminals use concave outlines too.
PATH v_tile,36,36, 9,0,27,0,31,1,34,4,36,9,36,27,35,31,32,34,27,36,9,36,5,35,2,32,0,27,0,9,1,5,4,2
PATH v_folderback,36,36, 5,11,6,9,15,9,18,12,29,12,31,14,30,26,6,26
PATH v_folderfront,36,36, 7,15,30,15,31,16,28,26,26,28,7,28,5,26
PATH v_page,36,36, 8,5,23,5,28,10,28,29,26,31,9,31,7,29,7,7
PATH v_pen,36,36, 12,25,13,20,24,9,27,12,16,23
PATH v_chevron,36,36, 7,10,9,8,19,17,9,26,7,24,15,17
PATH v_baseline,36,36, 19,23,29,23,29,25,19,25
PATH v_info,36,36, 13,15,21,15,21,26,25,26,25,28,12,28,12,26,17,26,17,18,13,18
PATH v_infodot,36,36, 17,8,20,8,22,10,21,13,18,14,16,12,16,10
PATH v_lamp,12,12, 4,0,8,0,11,2,12,5,12,7,11,10,8,12,4,12,1,10,0,7,0,5,1,2
PATH v_cross,12,12, 3,4,4,3,6,5,8,3,9,4,7,6,9,8,8,9,6,7,4,9,3,8,5,6
PATH v_dash,12,12, 3,5,9,5,9,7,3,7

PATH v_round_tl,8,8, 0,8, 1,4, 3,2, 5,1, 8,0, 8,8
PATH v_round_tr,8,8, 0,0, 3,1, 5,2, 7,4, 8,8, 0,8
PATH v_round_br,8,8, 8,0, 7,4, 5,6, 3,7, 0,8, 0,0
PATH v_round_bl,8,8, 8,8, 5,7, 3,6, 1,4, 0,0, 8,0
PATH v_resize,10,10, 0,8, 8,0, 9,1, 1,9
; Two layered contours. The first point starts at the physical hotspot.
PATH cursor_outer,13,18, 0,0, 0,15, 4,11, 7,17, 10,15, 7,10, 13,10
PATH cursor_inner,13,18, 1,2, 1,12, 4,9, 7,15, 8,14, 5,9, 10,9

active_coverage dd coverage_mix
; Palette indices for 1/4, 1/2, 3/4 coverage of each base-color pair.
section .bss
alignb 16
p4_mask_glyph resd 128
p4_mask_phase resd 128
p4_mask_rows  resd 128
p4_mask_bytes resb 128*512
section .text
coverage_mix:
    db 0,0,0,84,83,82,96,95,94,52,53,54,4,8,8,40,4,4,19,71,70,111,110,109,8,0,0,9,4,8,61,62,63,40,66,4,44,11,66,18,53,54,75,74,51,105,101,94,16,4,8,29,28,4,64,65,66,69,68,67,49,50,51,55,56,57
    db 82,83,84,1,1,1,39,58,1,3,58,1,85,86,87,98,105,39,77,77,78,7,58,1,88,89,90,91,92,93,10,1,1,104,105,39,52,59,58,15,15,58,79,80,81,93,58,1,37,102,39,60,59,58,46,15,58,76,77,78,79,80,81,120,7,58
    db 94,95,96,1,58,39,2,2,2,3,15,15,97,98,99,37,104,105,76,77,61,7,59,2,100,101,102,103,104,105,1,58,39,91,104,105,26,92,46,13,15,15,79,80,80,15,2,2,103,104,105,119,60,59,24,46,59,76,76,84,48,79,99,111,120,59
    db 54,53,52,1,58,3,15,15,3,3,3,3,106,107,108,91,26,27,77,2,15,7,15,3,22,23,24,25,26,27,1,58,3,44,26,27,18,24,13,13,13,3,79,47,46,15,3,3,25,26,27,119,18,13,27,27,13,76,99,46,48,47,46,120,120,13
    db 8,8,4,87,86,85,99,98,97,108,107,106,4,4,4,94,66,4,76,72,70,114,113,112,8,4,4,9,66,4,87,86,85,40,40,66,44,43,40,52,53,22,75,74,73,105,104,97,16,4,4,29,31,28,42,25,54,72,71,70,75,74,73,30,29,109
    db 4,4,40,39,105,98,105,104,37,27,26,91,4,66,94,5,5,5,76,72,85,120,60,91,4,66,40,40,40,54,39,105,98,11,22,22,44,25,106,52,107,91,20,75,63,46,104,37,16,54,5,32,118,112,26,53,103,72,71,63,75,74,63,33,110,112
    db 70,71,19,78,77,77,61,77,76,15,2,77,70,72,76,85,72,76,6,6,6,84,77,77,70,71,19,82,72,76,78,78,77,85,72,76,104,47,76,46,77,76,14,19,6,84,77,76,63,72,76,98,47,76,92,86,76,19,19,6,14,19,76,111,47,76
    db 109,110,111,1,58,7,2,59,7,3,15,7,112,113,114,91,60,120,77,77,84,7,7,7,115,116,117,118,119,120,1,58,7,32,60,120,18,120,120,13,59,7,79,80,59,15,15,7,103,119,120,33,111,120,24,120,7,76,80,59,48,47,59,111,120,7
    db 0,0,8,90,89,88,102,101,100,24,23,22,4,4,8,40,66,4,19,71,70,117,116,115,8,8,8,9,4,4,36,35,34,40,66,4,44,11,66,18,53,54,75,74,73,105,98,5,16,4,4,29,31,57,42,41,40,69,68,67,49,50,51,30,29,28
    db 8,4,9,93,92,91,105,104,103,27,26,25,4,66,9,54,40,40,76,72,82,120,119,118,4,4,9,9,9,9,39,38,37,11,40,9,44,65,11,52,23,65,75,74,94,46,104,103,16,66,9,32,31,11,45,44,43,72,71,100,75,74,94,33,32,31
    db 63,62,61,1,1,10,39,58,1,3,58,1,85,86,87,98,105,39,77,78,78,7,58,1,34,35,36,37,38,39,10,10,10,104,105,39,52,59,58,15,15,58,79,80,81,39,58,1,37,102,39,60,59,58,46,15,58,76,77,78,79,80,81,120,7,58
    db 4,66,40,39,105,104,105,104,91,27,26,44,66,40,40,22,22,11,76,72,85,120,60,32,4,66,40,9,40,11,39,105,104,11,11,11,44,44,65,52,26,44,48,71,63,46,104,53,40,40,11,32,118,31,45,64,25,72,71,82,75,74,100,33,17,118
    db 66,11,44,58,59,52,46,92,26,13,24,18,40,43,44,106,25,44,76,47,104,120,120,18,66,11,44,11,65,44,58,59,52,65,44,44,12,12,12,27,18,26,48,48,101,46,24,26,54,41,44,17,12,12,18,45,45,72,98,104,75,95,37,21,119,12
    db 54,53,18,58,15,15,15,15,13,3,13,13,22,53,52,91,107,52,76,77,46,7,59,13,54,53,18,65,23,52,58,15,15,44,26,52,26,18,27,13,13,13,79,47,105,15,13,13,106,23,52,119,18,108,52,27,13,76,47,46,48,47,92,111,120,13
    db 51,74,75,81,80,79,80,80,79,46,47,79,73,74,75,63,75,20,6,19,14,59,80,79,73,74,75,94,74,75,81,80,79,63,71,48,101,48,48,105,47,79,14,14,14,2,80,79,70,71,20,110,48,48,104,47,48,19,19,14,20,20,14,113,48,79
    db 94,101,105,1,58,93,2,2,15,3,3,15,97,104,105,37,104,46,76,77,84,7,15,15,5,98,105,103,104,46,1,58,39,53,104,46,26,24,46,13,13,15,79,80,2,15,15,15,103,104,46,119,60,46,24,46,46,76,76,2,48,47,105,111,120,59
    db 8,4,16,39,102,37,105,104,103,27,26,25,4,4,16,5,54,16,76,72,63,120,119,103,4,4,16,9,66,16,39,102,37,11,40,40,44,41,54,52,23,106,20,71,70,46,104,103,16,16,16,32,31,54,45,44,106,72,71,70,75,74,70,33,32,5
    db 4,28,29,58,59,60,59,60,119,13,18,119,28,31,29,112,118,32,76,47,98,120,111,33,57,31,29,11,31,32,58,59,60,31,118,32,12,12,17,108,18,119,48,48,110,46,60,119,54,31,32,17,17,17,18,12,17,72,48,110,75,48,110,21,33,33
    db 66,65,64,58,15,46,59,46,24,13,27,27,54,25,42,103,53,26,76,86,92,7,120,24,40,41,42,43,44,45,58,15,46,25,64,45,45,45,18,13,27,52,48,47,104,46,46,24,106,44,45,17,12,18,18,18,18,72,62,104,48,101,104,21,60,18
    db 67,68,69,78,77,76,84,76,76,46,99,76,70,71,72,63,71,72,6,19,19,59,80,76,67,68,69,100,71,72,78,77,76,82,71,72,104,98,72,46,47,76,14,19,19,2,76,76,70,71,72,110,48,72,104,62,72,19,19,19,20,14,19,60,47,48
    db 51,50,49,81,80,79,99,79,48,46,47,48,73,74,75,63,74,75,76,19,14,59,47,48,51,50,49,94,74,75,81,80,79,100,74,75,37,95,75,92,47,48,14,20,20,105,47,48,70,74,75,110,48,75,104,101,48,19,14,20,20,20,20,113,48,48
    db 57,56,55,58,7,120,59,120,111,13,120,120,109,29,30,112,110,33,76,47,111,7,120,111,28,29,30,31,32,33,58,7,120,118,17,33,12,119,21,13,120,111,79,48,113,59,120,111,5,32,33,33,33,21,18,60,21,48,47,60,48,48,113,21,21,21

%include "graphics/harbor.asm"

draw_ui_text:
    pusha
    xor r8d,r8d
.next:
    call utf8_next
    test dl,dl
    jz .done
    cmp dl,32
    jb .next
    call p4_pair_kern
    sub eax,r9d
    movzx ecx,dl
    cmp dl,32
    je .advance
    push rsi
    mov esi,[harbor_table+rcx*4-128]
    test esi,esi
    jnz .draw
    mov esi,[harbor_table+(63-32)*4]
.draw:
    call vector_glyph_path
    pop rsi
.advance:
    movzx ecx,byte [harbor_advances+rcx-32]
    add eax,ecx
    jmp .next
.done:
    popa
    ret

; UTF-8 bytes at ESI -> width in logical pixels in ECX, preserving ESI.
ui_text_width:
    push rsi
    push rdx
    push r8
    push r9
    xor r8d,r8d
    xor ecx,ecx
.next:
    call utf8_next
    test dl,dl
    jz .done
    cmp dl,32
    jb .next
    call p4_pair_kern
    sub ecx,r9d
    movzx edx,dl
    movzx edx,byte [harbor_advances+rdx-32]
    add ecx,edx
    jmp .next
.done:
    pop r9
    pop r8
    pop rdx
    pop rsi
    ret

p4_pair_kern:
    ; DL next CP866 glyph, R8B previous, R9D advance adjustment in design units.
    xor r9d,r9d
    cmp r8b,'T'
    je .round
    cmp r8b,'V'
    je .round
    cmp r8b,'W'
    je .round
    cmp r8b,'Y'
    je .round
    cmp r8b,0x92                    ; Cyrillic Т before а or о
    je .ru
    cmp r8b,0x93                    ; Cyrillic У
    je .ru
    cmp r8b,'A'
    jne .done
    cmp dl,'V'
    je .tight
    cmp dl,'W'
    je .tight
    cmp dl,'Y'
    jne .done
.tight:
    inc r9d
.done:
    mov r8b,dl
    ret
.round:
    cmp dl,'a'
    je .tight
    cmp dl,'e'
    je .tight
    cmp dl,'o'
    je .tight
    jmp .done
.ru:
    cmp dl,0xA0
    je .tight
    cmp dl,0xAE
    je .tight
    jmp .done

%macro UI_TEXT 4
    mov eax,%1
    mov ebx,%2
    mov esi,%3
    mov edi,%4
    call draw_ui_text
%endmacro
