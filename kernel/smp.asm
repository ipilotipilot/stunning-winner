; One BSP owns the scheduler queues and services. APs consume private jobs.
; APs never allocate, call a filesystem driver, or use a GUI scratch buffer.
section .bss
alignb 64
rt_cpus resb CPU_SIZE*MAX_CPU
rt_bsp_fx resb 512
rt_ids resb 256
rt_madt_count resd 1
section .text
rt_online dd 1
rt_apic db 0
rt_capable db 0
rt_batch db 0
rt_work db 0
rt_msg db 'Ring 3 execution CPUs=',0
rt_nx_msg db 'External programs disabled: NX or SYSCALL unavailable',0
rt_fallback db 'SMP startup incomplete, using BSP',0

rt_init:
    pusha
    mov ebx,rt_cpus
    mov qword [rbx+C_STACK],stack_top
    mov qword [rbx+C_TSS],tss64
    mov qword [rbx+C_FX],rt_bsp_fx
    mov dword [rbx+C_ONLINE],1
    cmp qword [pte_nx],0
    je .unsupported
    test dword [abs BI_EXT],1<<11
    jz .unsupported
    call rt_context_init
    mov byte [rt_capable],1
%ifdef RT_SMP
    call rt_start_aps
%endif
    mov eax,[rt_online]
    mov esi,rt_msg
    call log_hex
    popa
    ret
.unsupported:
    LOG rt_nx_msg
    popa
    ret

%ifdef RT_SMP
; R14 = MADT checked by p3_acpi_init. Compact CPU 0 is always the BSP,
; including systems with sparse LAPIC IDs. Refuse x2APIC and overrides.
rt_madt_ids:
    cmp dword [r14+36],0xfee00000
    jne .out
    mov eax,1
    cpuid
    shr ebx,24
    mov [rt_cpus+C_ID],ebx
    mov byte [rt_ids+rbx],1
    mov edx,[r14+4]
    lea rsi,[r14+44]
    lea rdi,[r14+rdx]
    mov ecx,1
    xor r8d,r8d
.next:
    cmp rsi,rdi
    jae .done
    movzx edx,byte [rsi+1]
    cmp byte [rsi],9
    je .out
    cmp byte [rsi],5
    je .out
    cmp byte [rsi],0
    jne .skip
    test byte [rsi+4],1
    jz .skip
    movzx eax,byte [rsi+3]
    cmp al,bl
    jne .ap
    inc r8d
    jmp .skip
.ap:
    cmp ecx,MAX_CPU
    jae .out
    cmp byte [rt_ids+rax],0
    jne .out
    imul r9d,ecx,CPU_SIZE
    mov [rt_cpus+r9+C_ID],eax
    inc ecx
    mov [rt_ids+rax],cl
.skip:
    add rsi,rdx
    jmp .next
.done:
    cmp r8d,1
    jne .out
    cmp ecx,[p3_acpi_cpus]
    jne .out
    mov [rt_madt_count],ecx
.out:
    ret

%define RT_LOW 0x7000
align 8
rt_tramp:
bits 16
    cli
    cld
    lgdt [cs:rt_low_gdtr-rt_tramp]
    mov eax,cr0
    or al,1
    mov cr0,eax
    jmp dword 8:rt_pm
rt_low_gdtr:
    dw 31
    dd rt_boot_gdt
rt_tramp_end:
bits 32
rt_pm:
    mov ax,DATA64
    mov ds,ax
    mov es,ax
    mov ss,ax
    mov eax,1
    cpuid
    shr ebx,24
    movzx edi,byte [rt_ids+ebx]
    sub edi,2
    cmp edi,MAX_CPU-2
    ja .halt
    inc edi
    imul edi,CPU_SIZE
    add edi,rt_cpus
    mov eax,cr4
    or eax,1<<5
    mov cr4,eax
    mov eax,ROOT_PT
    mov cr3,eax
    mov ecx,0xc0000080
    rdmsr
    or eax,(1<<8)|(1<<11)
    wrmsr
    mov eax,cr0
    or eax,0x80010000
    mov cr0,eax
    jmp CODE64:rt_long
.halt:
    hlt
    jmp .halt
bits 64
align 8
rt_boot_gdt:
    dq 0,0x00cf9a000000ffff,0x00cf92000000ffff,0x00af9a000000ffff

rt_long:
    mov ebx,edi
    mov rsp,[rbx+C_STACK]
    mov rdi,[rbx+C_GDT]
    lgdt [rdi+64]
    mov ax,0x30
    ltr ax
    lidt [idt64_ptr]
    call rt_context_init
    fninit
    ldmxcsr [sched_mxcsr]
    call rt_lapic_local
    mov dword [abs LAPIC+0x350],0x10000
    mov dword [abs LAPIC+0x360],0x10000
    mov dword [rbx+C_ONLINE],1
.idle:
    cli
    cmp dword [rbx+C_BUSY],1
    je .run
    sti
    hlt
    jmp .idle
.run:
    call rt_enter
    xor eax,eax
    xchg [rbx+C_BUSY],eax          ; release after CR3 switch and FXSAVE
    mov eax,[rt_cpus+C_ID]
    mov edx,CPU_DONE
    call rt_ipi
    jmp .idle

rt_lapic_local:
    mov dword [abs LAPIC+0x80],0
    mov dword [abs LAPIC+0xf0],0x100 | CPU_SPURIOUS
    mov dword [abs LAPIC+0x320],0x10000 | CPU_TIMER
    mov dword [abs LAPIC+0x3e0],3   ; divide by 16
    ret

; Hardware scope is deliberately limited to the validated TCG BIOS layout.
; Other machines retain the PIT scheduler with a single execution CPU.
rt_start_aps:
    cmp dword [abs BI+84],'UEFI'
    je .out
    test dword [abs BI_CPUID],1<<9
    jz .out
    mov eax,0x40000000
    cpuid
    cmp ebx,'TCGT'
    jne .out
    cmp ecx,'CGTC'
    jne .out
    cmp edx,'GTCG'
    jne .out
    cmp dword [rt_madt_count],0
    je .out
    mov ecx,0x1b
    rdmsr
    test eax,1<<11
    jz .out
    test eax,1<<10
    jnz .out
    test eax,1<<8
    jz .out
    test edx,edx
    jnz .out
    and eax,-4096
    cmp eax,0xfee00000
    jne .out
    mov esi,eax
    mov edi,LAPIC
    mov edx,0x1a
    call vmm_map
    test eax,eax
    jz .out
    mov eax,[abs LAPIC+0x20]
    shr eax,24
    cmp eax,[rt_cpus+C_ID]
    jne .out
    call rt_lapic_local
    mov byte [rt_apic],1
    cmp dword [rt_madt_count],1
    jbe .out
    cmp dword [abs BI_MODE_COUNT],(RT_LOW-MODES)/MODE_BYTES
    ja .out
    mov esi,rt_tramp
    mov edi,RT_LOW
    mov ecx,rt_tramp_end-rt_tramp
    rep movsb
    mov r12d,1
.alloc:
    imul ebx,r12d,CPU_SIZE
    add ebx,rt_cpus
    mov edi,9216
    call kmalloc
    test rax,rax
    jz .rollback
    mov [rbx+C_GDT],rax
    mov rdi,rax
    mov ecx,9216/8
    xor eax,eax
    rep stosq
    mov rdx,[rbx+C_GDT]
    mov rdi,rdx
    mov esi,kernel_gdt
    mov ecx,6
    rep movsq
    mov word [rdx+64],63
    mov [rdx+66],rdx
    lea rax,[rdx+128]
    mov [rbx+C_TSS],rax
    mov word [rdi],103
    mov [rdi+2],ax
    shr eax,16
    mov [rdi+4],al
    mov byte [rdi+5],0x89
    mov [rdi+7],ah
    lea rax,[rdx+256]
    mov [rbx+C_FX],rax
    lea rax,[rdx+5120]
    mov [rdx+128+36],rax
    add rax,4096
    mov [rdx+128+4],rax
    mov word [rdx+128+102],104
    mov [rbx+C_STACK],rax
    inc r12d
    cmp r12d,[rt_madt_count]
    jb .alloc
    mfence
    sti
    mov r12d,0xc500
    call .all
    call .delay
    mov r12d,0x8500
    call .all
    call .delay
    mov r12d,0x0600+(RT_LOW>>12)
    call .all
    call .delay
    call .all
    mov r8,[ticks]
    add r8,TIMER_HZ*3
.retry:
    mov ecx,1
.check:
    imul eax,ecx,CPU_SIZE
    cmp dword [rt_cpus+rax+C_ONLINE],1
    jne .wait
    inc ecx
    cmp ecx,[rt_madt_count]
    jb .check
    cli
    mov [rt_online],ecx
.out:
    ret
.wait:
    hlt
    cmp [ticks],r8
    jb .retry
    cli
    ; A delayed AP could still enter. Keep its GDT and private stacks live.
    LOG rt_fallback
    ret
.rollback:
    dec r12d
    jz .out
    imul ebx,r12d,CPU_SIZE
    mov rdi,[rt_cpus+rbx+C_GDT]
    call kfree
    jmp .rollback
.delay:
    mov rax,[ticks]
    add rax,2
.hlt:
    hlt
    cmp [ticks],rax
    jb .hlt
    ret
.all:
    mov r13d,1
.loop:
    imul eax,r13d,CPU_SIZE
    mov eax,[rt_cpus+rax+C_ID]
    mov edx,r12d
    call rt_ipi
    inc r13d
    cmp r13d,[rt_madt_count]
    jb .loop
    ret

; EAX destination APIC ID, EDX ICR low. IF is clear during job handoff.
rt_ipi:
    mov ecx,0x100000
.wait:
    test dword [abs LAPIC+0x300],1<<12
    jz .send
    pause
    loop .wait
    ret                             ; missed kicks are retried on the PIT
.send:
    shl eax,24
    mov [abs LAPIC+0x310],eax
    mov [abs LAPIC+0x300],edx
    ret
%endif
