; Common service entry for SYSCALL and INT 80h. The syscall trampoline never
; touches a user stack. KERNEL_GS_BASE is writable only by Ring 0, FSGSBASE
; and OSXSAVE stay off, IF/TF/DF are masked by IA32_FMASK on SYSCALL.
rt_syscall_entry:
    swapgs
    mov [gs:C_URSP],rsp
    mov rsp,[gs:C_KTOP]
    push qword 0x23
    push qword [gs:C_URSP]
    push r11
    push qword 0x2b
    push rcx
    swapgs
    push qword 0
    push qword 0x80
    jmp irq_common

; RBX = this CPU. Called once on every participating CPU.
rt_context_init:
    mov rax,cr0
    and rax,~(4|8)
    or eax,0x10022
    mov cr0,rax
    mov rax,cr4
    and rax,~((1<<18)|(1<<16)|(1<<8))
    or eax,(1<<9)|(1<<10)
    mov cr4,rax
    mov ecx,0xc0000102
    mov rax,rbx
    xor edx,edx
    wrmsr
    mov ecx,0xc0000081
    mov edx,0x00180018
    xor eax,eax
    wrmsr
    inc ecx
    mov eax,rt_syscall_entry
    xor edx,edx                   ; LSTAR is a 64-bit canonical code address
    wrmsr
    mov ecx,0xc0000084
    mov eax,0x57700
    wrmsr
    ret

; RBX=CPU, IF=0. After the private root is activated only supervisor aliases
; and the low direct map are referenced. All local TLB entries are non-global.
rt_enter:
    pusha
    mov [rbx+C_HOST],rsp
    mov rsi,[rbx+C_FX]
    fxsave64 [rsi]
    mov edi,[rbx+C_CURRENT]
    mov rax,[rdi+T_KSTACK]
    add rax,KSTACK_BYTES
    mov [rbx+C_KTOP],rax
    mov rdx,[rbx+C_TSS]
    mov [rdx+4],rax
    mov ecx,0xc0000080
    rdmsr
    or eax,1
    wrmsr
    mov ax,0x23
    mov ds,ax
    mov es,ax
    xor eax,eax
    mov fs,ax
    mov gs,ax
    mov ecx,0xc0000100
    mov rax,[rdi+T_TLS]
    xor edx,edx
    wrmsr
    fxrstor64 [rdi+T_FX]
    mov edx,[rdi+T_PROC]
    mov rcx,[rdx+P_ROOT]
    mov rsp,[rdi+T_FRAME]
    mov cr3,rcx
    inc dword [rbx+C_INVL]
    cmp byte [rt_apic],0
    je .clock
    mov dword [abs LAPIC+0x320],CPU_TIMER | 0x20000
    mov dword [abs LAPIC+0x380],320000
.clock:
    lfence
    rdtsc
    shl rdx,32
    or rax,rdx
    mov [rdi+T_START_TSC],rax
    mov [rbx+C_ENTRY],rax
    popa
    add rsp,16
    iretq

; CPL3 interrupted with the exact same 176-byte layout on every CPU.
; Only save locally here. Syscalls, destructors and MM run on the BSP after
; *all* CPUs have returned to ROOT_PT, including on error and cancellation.
rt_capture:
    mov ecx,0xc0000102
    rdmsr
    mov ebx,eax
    mov edi,[rbx+C_CURRENT]
    mov [rdi+T_FRAME],rbp
    mov rax,cr2
    mov [rdi+T_CR2],rax
    fxsave64 [rdi+T_FX]
    lfence
    rdtsc
    shl rdx,32
    or rax,rdx
    mov [rdi+T_END_TSC],rax
    mov [rbx+C_EXIT],rax
    sub rax,[rdi+T_START_TSC]
    add [rdi+T_CYCLES],rax
    add [rbx+C_TOTAL],rax
    inc dword [rbx+C_RUNS]
    cmp byte [rt_apic],0
    je .root
    mov dword [abs LAPIC+0x380],0
    mov dword [abs LAPIC+0x320],CPU_TIMER | 0x10000
.root:
    mov eax,ROOT_PT
    mov cr3,rax
    inc dword [rbx+C_INVL]
    mov ecx,0xc0000080
    rdmsr
    and eax,~1
    wrmsr
    mov ax,DATA64
    mov ds,ax
    mov es,ax
    mov ss,ax
    xor eax,eax
    mov fs,ax
    mov gs,ax
    xor edx,edx
    mov ecx,0xc0000100
    wrmsr
    mov rdx,[rbx+C_TSS]
    mov rcx,[rbx+C_STACK]
    mov [rdx+4],rcx
    mov rsp,[rbx+C_HOST]
    mov rsi,[rbx+C_FX]
    fxrstor64 [rsi]
    popa
    ret
