; Kernel CS 18h, data 10h, future user data/code 23h/2bh, TSS 30h.
align 8
kernel_gdt:
    dq 0,0,0x00cf92000000ffff,0x00af9a000000ffff
    dq 0x00cff2000000ffff,0x00affa000000ffff
tss_desc:
    dw 103,0
    db 0,0x89,0,0
    dq 0
gdt64_ptr:
    dw $-kernel_gdt-1
    dq kernel_gdt
idt64_ptr:
    dw 4095
    dq idt64
section .bss
alignb 16
tss64 resb 104
alignb 16
ist_space resb 16384
ist_top:
idt64 resb 4096
; Saved IRQ frame, address space root and kernel stack top.
struc task_context
 .frame: resq 1
 .root: resq 1
 .stack: resq 1
endstruc
boot_task resb task_context_size
section .text

interrupt_init:
    mov eax,tss64
    mov [tss_desc+2],ax
    shr eax,16
    mov [tss_desc+4],al
    mov [tss_desc+7],ah
    mov qword [tss64+4],stack_top
    mov qword [tss64+36],ist_top
    mov word [tss64+102],104
    mov qword [boot_task+task_context.stack],stack_top
    mov rax,cr3
    mov [boot_task+task_context.root],rax
    lgdt [gdt64_ptr]
    mov ax,0x30
    ltr ax
    mov edi,idt64
    mov esi,isr_table
    mov ecx,256
.gate:
    lodsd
    mov [rdi],ax
    mov word [rdi+2],CODE64
    mov word [rdi+4],0x8e00
    shr eax,16
    mov [rdi+6],ax
    add rdi,16
    loop .gate
    mov byte [idt64+8*16+4],1
%if STAGE >= 4
    mov byte [idt64+0x80*16+5],0xee  ; present DPL3 interrupt gate
%endif
%ifdef RUNTIME
    mov byte [idt64+3*16+5],0xee  ; INT3, captured only for the owning debugger
%endif
    lidt [idt64_ptr]
    ; Remap master/slave and start with only the PIT unmasked.
    mov al,0x11
    out 0x20,al
    out 0xa0,al
    mov al,32
    out 0x21,al
    mov al,40
    out 0xa1,al
    mov al,4
    out 0x21,al
    mov al,2
    out 0xa1,al
    mov al,1
    out 0x21,al
    out 0xa1,al
    mov al,0xfe
    out 0x21,al
    mov al,0xff
    out 0xa1,al
    xor al,al
    out 0x70,al
    ret

; Switch only to a root with the same kernel mappings. Future task bootstrap.
context_activate:
    mov rax,[rdi+task_context.root]
    mov rcx,[rdi+task_context.stack]
    mov [tss64+4],rcx
    mov cr3,rax
    ret

%assign n 0
%rep 256
isr_%+n:
%if n != 8 && n != 10 && n != 11 && n != 12 && n != 13 && n != 14 && n != 17 && n != 21 && n != 29 && n != 30
    push qword 0
%endif
    push qword n
    jmp irq_common
%assign n n+1
%endrep
isr_table:
%assign n 0
%rep 256
    dd isr_%+n
%assign n n+1
%endrep

irq_common:
    cld
    pusha
    mov rbp,rsp
    and rsp,-16
    mov rax,[rbp+120]
%if STAGE >= 4
%ifdef RUNTIME
    cmp eax,CPU_SPURIOUS
    je .restore
    cmp eax,CPU_KICK
    jb .ordinary
    cmp eax,CPU_DONE
    ja fault
    mov dword [abs LAPIC+0xb0],0
    cmp eax,CPU_TIMER
    jne .restore
    test byte [rbp+F_CS],3
    jz .restore
    cmp byte [rt_batch],0
    jne rt_capture
    jmp .restore
.ordinary:
    cmp byte [rt_batch],0
    je .legacy
    test byte [rbp+F_CS],3
    jz .legacy
    cmp eax,0x80
    je rt_capture
    cmp eax,32
    jae .legacy
    cmp eax,2
    je fault
    cmp eax,8
    je fault
    cmp eax,18
    je fault
    jmp rt_capture
.legacy:
%endif
    cmp eax,0x80
    je kprocess_syscall
    cmp eax,0x81                ; kernel-only software reschedule, not a PIC IRQ
    je .reschedule
%endif
    cmp eax,32
%if STAGE >= 4
    jb kprocess_fault
%else
    jb fault
%endif
    cmp eax,48
    jae fault
    cmp eax,32
    jne .device
    inc qword [ticks]
    jmp .ack
.device:
%if STAGE >= 3
    cmp eax,33
    je .input
    cmp eax,44
    jne .ack
.input:
    call input_irq
%endif
.ack:
    mov al,0x20
    cmp qword [rbp+120],40
    jb .master
    out 0xa0,al
.master:
    out 0x20,al
%ifdef RUNTIME
    cmp byte [rt_batch],0
    je .normal_schedule
    test byte [rbp+F_CS],3
    jnz rt_capture
    jmp .restore
.normal_schedule:
%endif
%if STAGE >= 4
    cmp byte [sched_live],0
    je .restore
    mov rdi,rbp
    mov esi,[rbp+120]
    call scheduler_interrupt
    mov rbp,rax
.restore:
%endif
    mov rsp,rbp
    popa
    add rsp,16
    iretq
%if STAGE >= 4
.reschedule:
    cmp byte [sched_live],0
    je fault
    mov rdi,rbp
    mov esi,0x81
    call scheduler_interrupt
    mov rbp,rax
    jmp .restore
%endif

fault:
    cli
    LOG panic_label
%macro REGLOG 2
    mov rax,%1
    mov esi,%2
    call log_hex
%endmacro
    REGLOG [rbp+120],fault_nr
    REGLOG [rbp+128],fault_error
    REGLOG [rbp+136],fault_rip
    REGLOG [rbp+144],fault_cs
    REGLOG [rbp+152],fault_flags
    REGLOG [rbp+160],fault_rsp
    REGLOG [rbp+112],fault_rax
    REGLOG [rbp+104],fault_rbx
    REGLOG [rbp+96],fault_rcx
    REGLOG [rbp+88],fault_rdx
    REGLOG cr0,fault_cr0
    REGLOG cr2,fault_cr2
    REGLOG cr3,fault_cr3
    REGLOG cr4,fault_cr4
    jmp stop_cpu
panic:
    cli
    LOG panic_label
    call serial_log
    jmp stop_cpu
panic_label db 'Kernel panic',0
fault_nr db 'Vector=',0
fault_error db 'Error=',0
fault_rip db 'RIP=',0
fault_rsp db 'RSP=',0
fault_cs db 'CS=',0
fault_flags db 'RFLAGS=',0
fault_rax db 'RAX=',0
fault_rbx db 'RBX=',0
fault_rcx db 'RCX=',0
fault_rdx db 'RDX=',0
fault_cr0 db 'CR0=',0
fault_cr2 db 'CR2=',0
fault_cr3 db 'CR3=',0
fault_cr4 db 'CR4=',0
