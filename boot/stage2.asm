bits 16
org 0x8000
%include "include/boot.inc"
    xor ax,ax
    mov es,ax
    mov ds,ax
    cld
    mov di,BI
    mov cx,0x1500
    rep stosw
    mov dword [BI],'MY64'
    mov dword [BI+4],4
    mov [BI_DRIVE],dl
    mov dword [BI_MAP],E820
    mov dword [BI_KERNEL],KERNEL_PHYS
    mov dword [BI_SIZE],KERNEL_SIZE
    mov dword [BI_MODES],MODES
    mov dword [BI_RESERVED],RANGES
    mov dword [BI_RESERVED_N],2
    mov dword [RANGES+8],0x100000 ; BIOS, loader, temporary stack, paging
    mov dword [RANGES+16],KERNEL_PHYS
    mov dword [RANGES+24],KERNEL_SIZE
    mov dx,0x3fb
    mov al,0x80
    out dx,al
    mov dx,0x3f8
    mov al,1
    out dx,al
    inc dx
    xor al,al
    out dx,al
    mov dx,0x3fb
    mov al,3
    out dx,al

    pushfd
    pop eax
    mov edx,eax
    xor eax,1<<21
    push eax
    popfd
    pushfd
    pop eax
    push edx
    popfd
    xor eax,edx
    test eax,1<<21
    jz bad_cpu
    xor eax,eax
    cpuid
    test eax,eax
    jz bad_cpu
    mov eax,1
    cpuid
    mov [BI_CPUID],edx
    mov [BI_CPU_ECX],ecx
    and edx,0x60
    cmp edx,0x60
    jne bad_cpu
    mov eax,0x80000000
    cpuid
    cmp eax,0x80000001
    jb bad_cpu
    mov eax,0x80000001
    cpuid
    mov [BI_EXT],edx
    test edx,1<<29
    jz bad_cpu
    call check_a20
    jne .a20
    mov ax,0x2401
    int 0x15
    call check_a20
    jne .a20
    in al,0x92
    and al,0xfe
    or al,2
    out 0x92,al
    call check_a20
    je bad_a20
.a20:
    xor ebx,ebx
    mov di,E820
.memory:
    cmp di,VESA
    jae bad_map
    mov eax,0xe820
    mov ecx,24
    mov edx,0x534d4150
    mov dword [di+20],1
    int 0x15
    jc .end_map
    cmp eax,0x534d4150
    jne bad_map
    cmp ecx,20
    jb bad_map
    test byte [di+20],1
    jz .next
    inc dword [BI_MAP_COUNT]
    add di,24
.next:
    test ebx,ebx
    jnz .memory
.end_map:
    ; Check every byte of low work area and extended kernel memory.
    mov eax,0x4000
    mov edx,STACK_TOP
    call check_ram
    mov eax,KERNEL_PHYS
    mov edx,0x300000
    call check_ram
    call video_probe
    mov bp,KERNEL_SECTORS
.load:
    mov ax,32
    cmp bp,ax
    jae .amount
    mov ax,bp
.amount:
    mov [dap+2],ax
    push ax
    mov si,dap
    mov dl,[BI_DRIVE]
    mov ah,0x42
    int 0x13
    pop ax
    jc bad_disk
    sub bp,ax
    add [dap+8],ax
    shl ax,5
    add [dap+6],ax
    test bp,bp
    jnz .load
    mov ecx,KERNEL_SECTORS*256
    mov ax,LOAD_AREA >> 4
    mov fs,ax
    xor si,si
    xor bx,bx
.sum:
    add bx,[fs:si]
    add si,2
    jnc .progress
    add ax,0x1000
    mov fs,ax
.progress:
    dec ecx
    jnz .sum
    cmp bx,KERNEL_SUM
    jne bad_sum
    mov bx,[BI_DEFAULT]
    or bx,0x4000
    mov ax,0x4f02
    int 0x10
    cmp ax,0x4f
    jne bad_video
    cli
    in al,0x70
    or al,128
    out 0x70,al
    lgdt [gdtr]
    lidt [pm_idtr]
    mov eax,cr0
    or eax,1
    mov cr0,eax
    jmp 0x08:protected

check_a20:
    pushf
    cli
    push es
    mov ax,0xffff
    mov es,ax
    mov al,[0x500]
    mov ah,[es:0x510]
    mov byte [0x500],0
    mov byte [es:0x510],0xff
    cmp byte [0x500],0xff
    mov [es:0x510],ah
    mov [0x500],al
    sete al
    pop es
    popf
    cmp al,1
    ret

check_ram:
    mov si,E820
    mov cx,[BI_MAP_COUNT]
    jcxz bad_mem
    xor bp,bp
.loop:
    cmp dword [si+4],0
    jne .skip
    mov ebx,[si]
    cmp ebx,edx
    jae .skip
    mov edi,ebx
    add edi,[si+8]
    jc .large
    cmp dword [si+12],0
    je .test
.large:
    mov edi,-1
.test:
    cmp edi,eax
    jbe .skip
    cmp dword [si+16],1
    jne bad_mem
    cmp ebx,eax
    ja .skip
    cmp edi,edx
    jb .skip
    inc bp
.skip:
    add si,24
    loop .loop
    test bp,bp
    jz bad_mem
    ret
bad_mem:
bad_map:
    mov si,msg_mem
    jmp error
bad_cpu:
    mov si,msg_cpu
    jmp error
bad_a20:
    mov si,msg_a20
    jmp error
bad_disk:
    mov si,msg_disk
    jmp error
bad_sum:
    mov si,msg_sum
    jmp error
bad_video:
    mov si,msg_video
error:
    mov ax,3
    int 0x10
.print:
    lodsb
    test al,al
    jz .stop
    mov ah,al
    mov dx,0x3fd
    mov cx,4096
.wait:
    in al,dx
    test al,32
    loopz .wait
    mov al,ah
    mov dx,0x3f8
    out dx,al
    mov ah,0xe
    mov bx,7
    int 0x10
    jmp .print
.stop:
    cli
    hlt
    jmp .stop

; 32-byte entry. 0 number,2 width,4 height,6 pitch,8 bpp,9 model,
; 10 attributes,12 PhysBasePtr,16 RGB masks,22 planes,24 valid.
video_probe:
    mov di,VESA
    mov dword [di],'VBE2'
    mov ax,0x4f00
    int 0x10
    cmp ax,0x4f
    jne bad_video
    cmp dword [VESA],'VESA'
    jne bad_video
    movzx eax,word [VESA+18]
    shl eax,16
    mov [BI_VRAM],eax
    lfs si,[VESA+14]
    mov bp,MODES
    mov dx,256
.next:
    test dx,dx
    jz .end
    dec dx
    cmp si,0xfffe
    jae .end
    mov cx,[fs:si]
    add si,2
    cmp cx,-1
    je .end
    push fs
    pusha
    mov di,INFO
    mov ax,0x4f01
    int 0x10
    cmp ax,0x4f
    popa
    pop fs
    jne .next
    push dx
    push si
    mov [bp],cx
    mov eax,[INFO+18]
    mov [bp+2],eax
    mov ax,[INFO+16]
    mov si,INFO+31
    cmp word [VESA+4],0x300
    jb .vbe2
    cmp word [INFO+50],0
    je .vbe2
    mov ax,[INFO+50]
    mov si,INFO+54
.vbe2:
    mov [bp+6],ax
    mov al,[INFO+25]
    mov ah,[INFO+27]
    mov [bp+8],ax
    mov ax,[INFO]
    mov [bp+10],ax
    mov eax,[INFO+40]
    mov [bp+12],eax
    mov eax,[si]
    mov [bp+16],eax
    mov ax,[si+4]
    mov [bp+20],ax
    mov al,[INFO+24]
    mov [bp+22],al
    mov ax,[bp+10]
    and ax,0x99
    cmp ax,0x99
    jne .skip
    cmp word [bp],0x100
    jb .skip
    cmp byte [bp+22],1
    jne .skip
    cmp dword [bp+12],0x80000000
    jb .skip
    cmp dword [bp+2],(480<<16)|640
    jne .skip
    cmp word [bp+8],0x408
    jne .skip
    cmp word [bp+6],640
    jb .skip
    movzx eax,word [bp+6]
    imul eax,480
    cmp eax,[BI_VRAM]
    ja .skip
    mov [BI_DEFAULT],cx
    mov eax,[bp+12]
    mov [BI_FB],eax
    mov eax,[bp+2]
    mov [BI_WIDTH],eax
    mov eax,[bp+6]
    mov [BI_PITCH],eax
    mov eax,[bp+16]
    mov [BI_MASK],eax
    mov ax,[bp+20]
    mov [BI_MASK+4],ax
.skip:
    pop si
    pop dx
    add bp,MODE_BYTES
    inc dword [BI_MODE_COUNT]
    jmp .next
.end:
    cmp word [BI_DEFAULT],0
    je bad_video
    ret

msg_cpu db 'MyOS: CPU requires x86-64 Long Mode',0
msg_mem db 'MyOS: insufficient E820 RAM',0
msg_disk db 'MyOS: IDE boot read error',0
msg_sum db 'MyOS: kernel checksum error',0
msg_video db 'MyOS: need VBE linear 640x480x8',0
msg_a20 db 'MyOS: A20 failed',0
align 4
dap db 16,0
    dw 0,0,LOAD_AREA >> 4
    dq KERNEL_LBA

align 8
gdt:
    dq 0,0x00cf9a000000ffff,0x00cf92000000ffff,0x00af9a000000ffff
gdtr:
    dw $-gdt-1
    dd gdt
bits 32
protected:
    mov ax,DATA64
    mov ds,ax
    mov es,ax
    mov ss,ax
    xor eax,eax
    mov fs,ax
    mov gs,ax
    mov esp,STACK_TOP
%ifdef TEST_PM_FAULT
    ud2
%endif
    cld
    mov edi,ROOT_PT
    mov ecx,5*1024
    rep stosd
    mov dword [ROOT_PT],ROOT_PT+0x1003
    mov dword [ROOT_PT+0x1000],ROOT_PT+0x2003
    mov dword [ROOT_PT+0x2000],ROOT_PT+0x3003
    mov dword [ROOT_PT+0x2008],ROOT_PT+0x4003
    mov edi,ROOT_PT+0x3008
    mov eax,0x1003
    mov ecx,1023
.fill:
    stosd
    add edi,4
    add eax,4096
    loop .fill
    mov esi,LOAD_AREA
    mov edi,KERNEL_PHYS
    mov ecx,KERNEL_SECTORS*128
    rep movsd
    mov eax,cr4
    or eax,1<<5
    mov cr4,eax
    mov eax,ROOT_PT
    mov cr3,eax
    mov ecx,0xc0000080
    rdmsr
    or eax,1<<8
    test dword [BI_EXT],1<<20
    jz .no_nx
    or eax,1<<11
.no_nx:
    wrmsr
    mov eax,cr0
    or eax,0x80010000
    mov cr0,eax
    lidt [lm_idtr]
    jmp CODE64:long_entry
bits 64
long_entry:
%ifdef TEST_LM_FAULT
    ud2
%endif
    mov rsp,STACK_TOP
    mov edi,BI
    mov eax,KERNEL_PHYS
    jmp rax
; Emergency exception gates are live until the kernel installs its IDT.
; All targets fit in 16 bits. Never use IRET during a failed transition.
bits 32
pm_emergency:
    mov al,'P'
    jmp short early_fault
bits 64
lm_emergency:
    mov al,'L'
early_fault:
    cli
    mov dx,0x3f8
    out dx,al
    mov al,'!'
    out dx,al
.halt:
    hlt
    jmp .halt
align 16
pm_gates:
%rep 32
    dw pm_emergency,0x08,0x8e00,0
%endrep
pm_idtr:
    dw $-pm_gates-1
    dd pm_gates
align 16
lm_gates:
%rep 32
    dw lm_emergency,CODE64,0x8e00,0
    dq 0
%endrep
lm_idtr:
    dw $-lm_gates-1
    dd lm_gates
times STAGE_SECTORS*512 - ($-$$) db 0
