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
    ; SeaVGABIOS has a fixed catalogue; Standard VGA also accepts native
    ; DISPI geometries. Add one explicit RGB565 mode, without fabricating a
    ; BIOS call. Its 9,907,200-byte surface fits the default 16 MiB BAR.
    ; +28 distinguishes the driver's entry from firmware entries.
    cmp dword [rbp+BI_MODE_COUNT-BI],256
    jae .finish
    mov r8d,[mode_count]
.unique_wide:
    test r8d,r8d
    jz .wide
    dec r8d
    mov esi,[mode_table+r8*4]
    cmp dword [rsi+2],(1440<<16)|3440
    jne .unique_wide
    cmp byte [rsi+8],16
    jne .unique_wide
    jmp .finish
.wide:
    mov esi,wide_template
    mov edi,r14d
    mov ecx,MODE_BYTES/4
    rep movsd
    mov eax,[fb_phys]
    mov [r14+12],eax
    call video_candidate
    jc .finish
    mov eax,[mode_count]
    mov [mode_table+rax*4],r14d
    inc dword [mode_count]
    inc dword [rbp+BI_MODE_COUNT-BI]
    mov dword [r14+24],1
.finish:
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
    call video_palette
    call layout
    clc
    ret
.bad:
    stc
    ret

; Palette pair selected without changing the current video mode or pointer.
video_palette:
    pusha
    mov eax,[current_mode]
    mov ebp,[mode_table+rax*4]
    mov esi,palette
    mov r8d,palette_end
    mov edx,coverage_mix
    cmp byte [dark_mode],0
    je .selected
    mov esi,dark_palette
    mov r8d,dark_palette_end
    mov edx,dark_coverage
.selected:
    mov [active_coverage],edx
    cmp dword [pixel_bytes],1
    jne .rgb
    mov dx,0x3c8
    xor eax,eax
    out dx,al
    inc edx
    mov ecx,r8d
    sub ecx,esi
.dac:
    lodsb
    shr al,2
    out dx,al
    loop .dac
    jmp .done
.rgb:
    mov edi,native_colors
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
    cmp esi,r8d
    jb .color
.done:
    popa
    ret

%include "graphics/present.asm"
%include "graphics/dark_palette.asm"

palette:
    db 255,255,255, 24,36,55, 79,94,117, 35,88,189
    db 234,240,247, 201,212,226, 205,57,66, 27,137,102
    db 248,250,253, 211,230,255, 24,34,52, 185,216,248
    db 124,179,232, 60,108,189, 243,176,68, 61,87,135
    db 224,217,248, 130,219,206, 93,148,220, 244,110,100
    db 255,199,91, 83,199,153
    db 195,210,237
    db 142,169,221
    db 88,129,205
    db 167,195,239
    db 123,159,222
    db 79,124,206
    db 207,237,228
    db 166,225,203
    db 124,212,178
    db 179,222,230
    db 147,215,204
    db 115,207,179
    db 192,196,203
    db 136,142,153
    db 80,88,102
    db 164,181,204
    db 118,132,154
    db 71,83,103
    db 209,225,245
    db 171,199,237
    db 132,174,228
    db 182,210,246
    db 152,189,238
    db 123,169,229
    db 90,116,165
    db 145,144,140
    db 200,171,116
    db 255,213,132
    db 255,227,173
    db 255,241,214
    db 90,130,206
    db 145,172,222
    db 200,213,239
    db 126,213,179
    db 169,227,204
    db 212,241,230
    db 51,80,91
    db 77,127,129
    db 104,173,168
    db 82,89,103
    db 140,145,154
    db 197,200,204
    db 134,175,229
    db 174,202,238
    db 215,228,246
    db 252,219,216
    db 250,183,178
    db 247,146,139
    db 237,208,210
    db 239,175,174
    db 242,143,137
    db 239,230,208
    db 245,220,169
    db 250,209,130
    db 189,92,89
    db 134,73,78
    db 79,55,66
    db 197,158,82
    db 140,118,73
    db 82,77,64
    db 197,200,205
    db 140,146,155
    db 82,91,105
    db 182,189,199
    db 129,138,151
    db 77,87,103
    db 192,197,204
    db 136,143,154
    db 80,90,105
    db 164,182,205
    db 118,133,155
    db 71,85,105
    db 211,215,221
    db 167,175,186
    db 123,134,152
    db 195,204,215
    db 157,167,182
    db 118,131,150
    db 206,211,219
    db 164,172,185
    db 121,133,151
    db 178,196,221
    db 145,162,186
    db 112,128,152
    db 184,202,233
    db 135,164,218
    db 85,126,204
    db 198,226,217
    db 141,196,179
    db 84,167,140
    db 182,214,211
    db 131,189,175
    db 79,163,138
    db 193,222,215
    db 138,194,178
    db 82,165,140
    db 165,207,217
    db 119,184,179
    db 73,160,140
palette_end:

wide_template:
    dw 0xff00,3440,1440,6880
    db 16,6
    dw 0x99
    dd 0
    dw 0x0b05,0x0506,0x0005
    db 1,0
    dd 0,1                  ; validated, driver-defined source marker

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
ui_scale dd 4             ; quarter units: four is 100%
dark_mode db 0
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
