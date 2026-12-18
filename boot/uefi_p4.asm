; Native x86-64 PE32+ UEFI application. Uses Microsoft x64 firmware ABI.
; QEMU PC, Standard VGA, primary ATA master only; no BIOS interrupts/CSM.
bits 64
default rel
%include "include/boot.inc"
%define TRAMP 0x8000
section .text
global efi_main
efi_main:
    ; Preserve all Microsoft nonvolatile GPRs if we return to firmware.
    push rbp
    push rbx
    push rdi
    push rsi
    push r12
    push r13
    push r14
    push r15
    sub rsp,40
    cld
    mov [handle],rcx
    mov rax,[rdx+96]
    mov [bs],rax
    lea rsi,[msg_start]
    call trace
    lea rcx,[gop_guid]
    xor edx,edx
    lea r8,[gop]
    call [rax+320]                        ; LocateProtocol(GraphicsOutput)
    test rax,rax
    jnz .error
    mov rax,[gop]
    mov rax,[rax+24]
    mov rdx,[rax+24]                      ; GOP FrameBufferBase
    test rdx,rdx
    jz .error
    mov [fbaddr],rdx
    shr rdx,32
    jnz .error
    mov rdx,[rax+32]                      ; validated visible size, NOT assumed VRAM
    cmp rdx,640*480
    jb .error
    cmp rdx,16*1024*1024
    ja .error
    mov [fbsize],edx
    mov rdi,[rax+8]
    cmp dword [rdi+12],1                 ; BGRX8, Standard VGA's GOP
    jne .error
    mov eax,[rdi+4]
    mov edx,[rdi+8]
    cmp eax,4096
    ja .error
    cmp eax,640
    jb .error
    cmp edx,4096
    ja .error
    cmp edx,480
    jb .error
    cmp eax,[rdi+32]
    jne .error
    mov [gwidth],ax
    mov [gheight],dx
    imul eax,edx
    shl eax,2
    cmp eax,[fbsize]
    ja .error
    ; Claim fixed legacy BootInfo, stack, paging workspace and exact kernel
    ; physical region from the firmware FIRST. Refuse occupied addresses.
    mov dword [errstep],2
    mov ecx,2                            ; AllocateAddress
    mov edx,2                            ; EfiLoaderData
    mov r8d,0x5b                         ; [5000,60000)
    lea r9,[lowaddr]
    mov rax,[bs]
    call [rax+40]                        ; AllocatePages
    test rax,rax
    jnz .error
    mov byte [gotlow],1
    mov dword [errstep],3
    mov ecx,2
    mov edx,2
    mov r8d,0x200
    lea r9,[kernaddr]
    mov rax,[bs]
    call [rax+40]
    test rax,rax
    jnz .error
    mov byte [gotkernel],1
    mov edi,BI
    mov ecx,0x3000/4
    xor eax,eax
    rep stosd
    mov edi,BI
    mov dword [rdi],'MY64'
    mov dword [rdi+4],4
    mov byte [rdi+8],0x80                ; primary ATA master MyFS3 image
    mov dword [rdi+16],E820
    mov dword [rdi+24],KERNEL_PHYS
    mov dword [rdi+32],kernend-kern
    mov dword [rdi+44],MODES
    mov dword [rdi+48],2
    mov dword [rdi+52],0x4100
    mov rax,[fbaddr]
    mov [rdi+56],rax
    mov eax,[fbsize]
    mov [rdi+64],eax
    mov dword [rdi+68],(480<<16)|640
    mov word [rdi+72],640
    mov byte [rdi+74],8
    mov dword [rdi+84],'UEFI'
    mov dword [rdi+88],RANGES
    mov dword [rdi+96],2
    mov dword [rdi+RANGES-BI+8],0x100000
    mov dword [rdi+RANGES-BI+16],KERNEL_PHYS
    mov dword [rdi+RANGES-BI+24],kernend-kern
    mov eax,1
    cpuid
    mov [rdi+36],edx
    mov [rdi+100],ecx
    mov eax,0x80000001
    cpuid
    mov [rdi+40],edx
    lea rsi,[modes]
    mov edi,MODES
    mov ecx,2*MODE_BYTES
    rep movsb
    mov eax,[fbaddr]
    mov edi,MODES
    mov [rdi+12],eax
    mov [rdi+MODE_BYTES+12],eax
    mov eax,[gwidth]                     ; packed width and height
    mov [rdi+MODE_BYTES+2],eax
    shl ax,2
    mov [rdi+MODE_BYTES+6],ax
    lea rsi,[kern]
    mov edi,KERNEL_PHYS
    mov ecx,kernend-kern
    rep movsb
    lea rsi,[trampoline]
    mov edi,TRAMP
    mov ecx,trampend-trampoline
    rep movsb
    mov dword [tries],3
    mov dword [errstep],4
.map:
    lea rcx,[mapsize]
    mov qword [rcx],65536
    lea rdx,[mapbuf]
    lea r8,[mapkey]
    lea r9,[stride]
    lea rax,[mapver]
    mov [rsp+32],rax
    mov rax,[bs]
    call [rax+56]                        ; GetMemoryMap
    test rax,rax
    jnz .error
    mov r10,[stride]
    cmp r10,40
    jb .error
    cmp r10,512
    ja .error
    lea rsi,[mapbuf]
    mov r11,[mapsize]
    cmp r11,65536
    ja .error
    mov edi,E820
    xor ebp,ebp
.each:
    test r11,r11
    jz .mapped
    sub r11,r10
    jc .error
    cmp dword [rsi],7                    ; only EFI conventional memory is free
    jne .next
    bt qword [rsi+32],63                ; EFI_MEMORY_RUNTIME never reclaimable
    jc .next
    cmp edi,VESA-24
    ja .error
    mov rax,[rsi+8]
    mov [rdi],rax
    mov rax,[rsi+24]
    mov rdx,rax
    shr rdx,52
    jnz .error
    shl rax,12
    mov [rdi+8],rax
    mov qword [rdi+16],0x1
    mov dword [rdi+20],1
    add edi,24
    inc ebp
.next:
    add rsi,r10
    jmp .each
.mapped:
    test ebp,ebp
    jz .error
    mov edi,BI
    mov [rdi+12],ebp
    mov rcx,[handle]
    mov rdx,[mapkey]
    mov rax,[bs]
    mov byte [exitattempt],1
    call [rax+232]                       ; ExitBootServices
    test rax,rax
    jz .handoff
    mov ecx,2                            ; EFI_INVALID_PARAMETER = stale map key
    bts rcx,63
    cmp rax,rcx
    jne .error_after
    dec dword [tries]
    jnz .map
.error_after:
    ; Firmware may already be partially shut down. Never invoke console
    ; services/return to boot manager after an attempted ExitBootServices.
    lea rsi,[msg_exit]
    call trace
    cli
.halt:
    hlt
    jmp .halt
.handoff:
    cli
    lea rsi,[msg_handoff]
    call trace
    mov eax,TRAMP
    jmp rax
.error:
    cmp byte [exitattempt],0
    jne .error_after
    ; Report a compact stage marker; never write a disk on failure.
    lea rsi,[msg_fail]
    call trace
    mov eax,[errstep]
    add al,'0'
    mov dx,0x3f8
    out dx,al
    cmp byte [gotkernel],0
    je .freelow
    mov rcx,[kernaddr]
    mov edx,0x200
    mov rax,[bs]
    call [rax+48]
.freelow:
    cmp byte [gotlow],0
    je .ret
    mov rcx,[lowaddr]
    mov edx,0x5b
    mov rax,[bs]
    call [rax+48]
.ret:
    mov eax,3                            ; EFI_UNSUPPORTED
    bts rax,63
    add rsp,40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rsi
    pop rdi
    pop rbx
    pop rbp
    ret
trace:
    push rax
    push rdx
    mov dx,0x3f8
.loop:
    lodsb
    test al,al
    jz .done
    out dx,al
    jmp .loop
.done:
    pop rdx
    pop rax
    ret
; This position-independent block runs low, with no firmware calls. Its GDT
; selector layout and first four MiB of mappings match the BIOS kernel contract.
trampoline:
    cld
    mov esp,STACK_TOP
    lgdt [rel gdtr]
    push qword CODE64
    lea rax,[rel .segments]
    push rax
    retfq
.segments:
    mov ax,DATA64
    mov ds,ax
    mov es,ax
    mov ss,ax
    xor eax,eax
    mov fs,ax
    mov gs,ax
    mov edi,ROOT_PT
    mov ecx,5*1024
    rep stosd
    mov edi,ROOT_PT
    mov dword [rdi],ROOT_PT+0x1003
    mov dword [rdi+0x1000],ROOT_PT+0x2003
    mov dword [rdi+0x2000],ROOT_PT+0x3003
    mov dword [rdi+0x2008],ROOT_PT+0x4003
    mov edi,ROOT_PT+0x3008
    mov eax,0x1003
    mov ecx,1023
.fill:
    stosd
    add edi,4
    add eax,4096
    loop .fill
    mov edi,BI
    mov ecx,0xc0000080
    rdmsr
    test dword [rdi+40],1<<20
    jz .nx
    or eax,1<<11
.nx:
    wrmsr
    mov eax,ROOT_PT
    mov cr3,rax
    mov rax,cr0
    or eax,1<<16
    mov cr0,rax
    mov eax,KERNEL_PHYS
    jmp rax
align 8
gdt: dq 0,0x00cf9a000000ffff,0x00cf92000000ffff,0x00af9a000000ffff
gdtr: dw gdtr-gdt-1
    dq TRAMP+gdt-trampoline
trampend:
section .rdata
align 8
gop_guid: dd 0x9042a9de
    dw 0x23dc,0x4a38
    db 0x96,0xfb,0x7a,0xde,0xd0,0x80,0x51,0x6a
modes:
    dw 0x4100,640,480,640
    db 8,4
    dw 0x99
    dd 0,0
    dw 0
    db 1,0
    dd 0,1                            ; explicit driver mode, not a VBE query
    dw 0x4101,0,0,0
    db 32,6
    dw 0x99
    dd 0,0x08081008
    dw 8
    db 1,0
    dd 0,1
msg_start db 'MyOS UEFI: native PE32+',13,10,0
msg_handoff db 'MyOS UEFI: GOP + memory map; boot services exited; handing off',13,10,0
msg_fail db 'MyOS UEFI: unsupported firmware/layout, stage ',0
msg_exit db 'MyOS UEFI: failed to exit boot services',13,10,0
align 8
kern: incbin EFI_KERNEL
kernend:
section .data
; Relocation anchor for the PE image; all executable addresses are otherwise RIP-relative.
reloc_anchor dq efi_main
lowaddr dq BI
kernaddr dq KERNEL_PHYS
errstep dd 1
section .bss
alignb 8
gop resq 1
bs resq 1
handle resq 1
fbaddr resq 1
fbsize resd 1
gwidth resw 1
gheight resw 1
gotlow resb 1
gotkernel resb 1
exitattempt resb 1
alignb 8
mapsize resq 1
mapkey resq 1
stride resq 1
mapver resd 1
tries resd 1
mapbuf resb 65536
