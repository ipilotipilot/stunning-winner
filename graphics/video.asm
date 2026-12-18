; QEMU Standard VGA. Match PCI BAR0 and VBE before touching DISPI ports.
%define LFB 0x70000000
%define FRAME 0x50000000
%define DISPI_INDEX 0x1ce
%define DISPI_DATA  0x1cf

dispi_read:
    mov dx,DISPI_INDEX
    out dx,ax
    inc dx
    in ax,dx
    movzx eax,ax
    ret
dispi_write:
    mov dx,DISPI_INDEX
    out dx,ax
    inc dx
    mov eax,ecx
    out dx,ax
    ret

video_init:
    mov ebp,BI
    mov r12d,0x80000000
.device:
    mov eax,r12d
    mov dx,0xcf8
    out dx,eax
    mov dx,0xcfc
    in eax,dx
    cmp eax,0x11111234
    je .bar
    add r12d,0x800
    cmp r12d,0x80010000
    jb .device
    jmp video_failed
.bar:
    lea eax,[r12+0x10]
    mov dx,0xcf8
    out dx,eax
    mov dx,0xcfc
    in eax,dx
    and eax,-16
    cmp eax,[rbp+BI_FB-BI]
    jne video_failed
    test eax,4095
    jnz video_failed
    mov [fb_phys],eax
    xor eax,eax
    call dispi_read
    cmp eax,0xb0c2
    jb video_failed
    cmp eax,0xb0c5
    ja video_failed
    mov r13d,[rbp+BI_VRAM-BI]
    test r13d,r13d
    jz video_failed
    cmp r13d,0x1000000
    ja video_failed
    xor r12d,r12d
.mmio:
    lea edi,[r12+LFB]
    mov esi,[fb_phys]
    add esi,r12d
    jc video_failed
    mov edx,0x1a              ; writable, PWT + PCD, NX if available
    call vmm_map
    test eax,eax
    jz video_failed
    add r12d,4096
    cmp r12d,r13d
    jb .mmio
    mov r14d,MODES
    mov r15d,[rbp+BI_MODE_COUNT-BI]
    cmp r15d,256
    ja video_failed
.probe:
    test r15d,r15d
    jz .end
    call video_candidate
    jc .skip
    mov eax,[mode_count]
    mov [mode_table+rax*4],r14d
    mov dword [r14+24],1
    cmp word [r14+2],640
    jne .add
    cmp word [r14+4],480
    jne .add
    cmp byte [r14+8],8
    jne .add
    mov [safe_mode],eax
.add:
    inc dword [mode_count]
.skip:
    add r14d,MODE_BYTES
    dec r15d
    jmp .probe
.end:
    mov qword [rbp+112],FRAME
    mov eax,[safe_mode]
    call video_set
    jc video_failed
    mov eax,[mode_count]
    mov esi,msg_modes
    call log_hex
    ret
video_failed:
    mov esi,msg_video_error
    jmp panic

; Bochs DISPI uses tightly packed pixels and native BGR/555/565 formats.
video_candidate:
    cmp word [r14],0x100
    jb .bad
    mov ax,[r14+10]
    and ax,0x99
    cmp ax,0x99
    jne .bad
    mov eax,[r14+12]
    cmp eax,[fb_phys]
    jne .bad
    cmp byte [r14+22],1
    jne .bad
    movzx eax,word [r14+2]
    movzx ebx,word [r14+4]
    cmp eax,320
    jb .bad
    cmp eax,4096
    ja .bad
    test eax,7
    jnz .bad
    cmp ebx,200
    jb .bad
    cmp ebx,4096
    ja .bad
    movzx ecx,byte [r14+8]
    cmp ecx,8
    jne .rgb
    cmp byte [r14+9],4
    jne .bad
    jmp .size
.rgb:
    cmp byte [r14+9],6
    jne .bad
    cmp ecx,15
    je .rgb15
    cmp ecx,16
    je .rgb16
    cmp ecx,24
    je .direct
    cmp ecx,32
    jne .bad
.direct:
    cmp dword [r14+16],0x08081008
    jne .bad
    cmp word [r14+20],8
    jne .bad
    jmp .size
.rgb15:
    cmp dword [r14+16],0x05050a05
    jne .bad
    jmp .blue
.rgb16:
    cmp dword [r14+16],0x05060b05
    jne .bad
.blue:
    cmp word [r14+20],5
    jne .bad
.size:
    add ecx,7
    shr ecx,3
    imul eax,ecx
    cmp ax,[r14+6]
    jne .bad
    imul eax,ebx
    cmp eax,r13d
    ja .bad
    clc
    ret
.bad:
    stc
    ret

; Commit additional RAM only for a larger desktop. Keep the previous frame
; capacity through preview, so cancel and emergency reset cannot run out.
frame_grow:
    mov r12d,[frame_capacity]
    mov r13d,r12d
    mov r14d,eax
.more:
    cmp r13d,r14d
    jae .ok
    call pmm_alloc
    test rax,rax
    jz .fail
    mov r15,rax
    mov rsi,rax
    lea edi,[r13+FRAME]
    mov edx,2
    call vmm_map
    test eax,eax
    jz .release
    add r13d,4096
    jmp .more
.release:
    mov rdi,r15
    call pmm_release
.fail:
    mov [frame_capacity],r13d
    mov eax,r12d
    call frame_trim
    stc
    ret
.ok:
    mov [frame_capacity],r13d
    clc
    ret

frame_commit:
    mov eax,[canvas_w]
    imul eax,[canvas_h]
frame_trim:
    mov r12d,eax
    add r12d,4095
    and r12d,-4096
.more:
    mov edi,[frame_capacity]
    cmp edi,r12d
    jbe .done
    sub edi,4096
    mov [frame_capacity],edi
    add edi,FRAME
    call vmm_unmap
    mov rdi,rax
    call pmm_release
    test eax,eax
    jz memory_failed
    jmp .more
.done:
    ret

video_set:
    cmp eax,[mode_count]
    jae .bad
    mov [target_mode],eax
    mov ebp,[mode_table+rax*4]
    movzx eax,word [rbp+2]
    movzx ebx,word [rbp+4]
    mov ecx,640
    cmp eax,ecx
    cmovb eax,ecx
    mov ecx,480
    cmp ebx,ecx
    cmovb ebx,ecx
    imul eax,ebx
    call frame_grow
    jc .bad
    mov eax,4
    xor ecx,ecx
    call dispi_write
    mov eax,1
    movzx ecx,word [rbp+2]
    call dispi_write
    mov eax,2
    movzx ecx,word [rbp+4]
    call dispi_write
    mov eax,3
    movzx ecx,byte [rbp+8]
    call dispi_write
    mov eax,4
    mov ecx,0xc1
    call dispi_write
    mov eax,6
    movzx ecx,word [rbp+2]
    call dispi_write
    mov eax,8
    xor ecx,ecx
    call dispi_write
    mov eax,9
    call dispi_write
    mov eax,1
    call dispi_read
    cmp ax,[rbp+2]
    jne .bad
    mov eax,2
    call dispi_read
    cmp ax,[rbp+4]
    jne .bad
    mov eax,3
    call dispi_read
    cmp al,[rbp+8]
    jne .bad
    mov eax,6
    call dispi_read
    cmp ax,[rbp+2]
    jne .bad
    mov eax,4
    call dispi_read
    and eax,0x41
    cmp eax,0x41
    jne .bad
    mov eax,[target_mode]
    mov [current_mode],eax
    movzx eax,word [rbp+2]
    mov [screen_w],eax
    mov ecx,640
    cmp eax,ecx
    cmovb eax,ecx
    mov [canvas_w],eax
    shr eax,1
    mov [pointer_x],eax
    movzx eax,word [rbp+4]
    mov [screen_h],eax
    mov ecx,480
    cmp eax,ecx
    cmovb eax,ecx
    mov [canvas_h],eax
    shr eax,1
    mov [pointer_y],eax
    movzx eax,word [rbp+6]
    mov [pitch],eax
    movzx eax,byte [rbp+8]
    add eax,7
    shr eax,3
    mov [pixel_bytes],eax
    cmp eax,1
    jne .rgb
    mov esi,palette
    mov dx,0x3c8
    xor eax,eax
    out dx,al
    inc edx
    mov ecx,palette_end-palette
.dac:
    lodsb
    shr al,2
    out dx,al
    loop .dac
    jmp .layout
.rgb:
    mov edi,native_colors
    mov esi,palette
.color:
    xor ebx,ebx
    xor edx,edx
.channel:
    movzx eax,byte [rsi]
    inc esi
    movzx ecx,byte [rbp+16+rdx]
    neg ecx
    add ecx,8
    shr eax,cl
    mov cl,[rbp+17+rdx]
    shl eax,cl
    or ebx,eax
    add edx,2
    cmp edx,6
    jb .channel
    mov eax,ebx
    stosd
    cmp esi,palette_end
    jb .color
.layout:
    call layout
    clc
    ret
.bad:
    stc
    ret

%include "graphics/present.asm"

cursor_shape:
    db 'X...........'
    db 'XX..........'
    db 'XoX.........'
    db 'XooX........'
    db 'XoooX.......'
    db 'XooooX......'
    db 'XoooooX.....'
    db 'XooooooX....'
    db 'XoooooooX...'
    db 'XooooooooX..'
    db 'XoooooXXXXX.'
    db 'XooXooX.....'
    db 'XoX.XooX....'
    db 'XX..XooX....'
    db 'X....XooX...'
    db '.....XXXX...'

palette:
    db 255,255,255, 24,36,55, 79,94,117, 35,88,189
    db 234,240,247, 201,212,226, 205,57,66, 27,137,102
    db 248,250,253, 211,230,255, 24,34,52, 185,216,248
    db 124,179,232, 60,108,189, 243,176,68, 61,87,135
    db 224,217,248, 130,219,206, 93,148,220, 244,110,100
    db 255,199,91, 83,199,153
palette_end:

fb_phys dd 0
mode_count dd 0
safe_mode dd -1
target_mode dd 0
current_mode dd 0
screen_w dd 640
screen_h dd 480
canvas_w dd 640
canvas_h dd 480
pitch dd 640
pixel_bytes dd 1
ui_scale dd 1
desk_w dd 640
desk_h dd 480
frame_capacity dd 0
msg_modes db 'DISPI modes=',0
msg_video_error db 'Need QEMU Standard VGA with linear framebuffer',0
section .bss
alignb 4
mode_table resd 256
native_colors resd 256
section .text
