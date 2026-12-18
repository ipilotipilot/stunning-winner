; Single-CPU kernel scheduler. No privilege change or userspace entry here.
; All manipulations of the runnable set are performed with maskable IRQs off.
; Slot 0 = boot/desktop, 1 = idle, 2..7 = kernel threads; slot != public TID.
%define KTHREAD_SLOTS 8
%define KT_FREE 0
%define KT_READY 1
%define KT_RUNNING 2
%define KT_SLEEP 3
%define KT_JOIN 4
%define KT_DEAD 5
%define KT_INPUT 6
%define KT_PAUSED 7
%define KT_STACK 8192
%define KT_STRIDE (4096+KT_STACK)
; Indexed arrays have one element per slot. The boot stack keeps its own guard.
section .bss
alignb 4096
kt_stack_area resb (KTHREAD_SLOTS-1)*KT_STRIDE
alignb 16
kt_fx resb KTHREAD_SLOTS*512
kt_fx_clean resb 512
kt_frame resq KTHREAD_SLOTS
kt_top resq KTHREAD_SLOTS
kt_id resq KTHREAD_SLOTS
kt_time resq KTHREAD_SLOTS
kt_wake resq KTHREAD_SLOTS
kt_joined resq KTHREAD_SLOTS      ; target TID, zero if not waiting
kt_join_result resq KTHREAD_SLOTS ; copy on wake, survives immediate reap
kt_exit_code resq KTHREAD_SLOTS
kt_tls resq KTHREAD_SLOTS        ; one native pointer-sized thread-local cell
kt_state resb KTHREAD_SLOTS
kt_quantum resb KTHREAD_SLOTS    ; weighted RR, positive bounded 1..3
section .text
sched_next_tid dq 3
sched_current dd 0
sched_left db 2
sched_live db 0
sched_mxcsr dd 0x1f80

scheduler_init:
    pushfq
    cli
    push rbx
    ; AMD64 baseline includes FXSAVE, SSE2 and x87. Do not expose OSXSAVE;
    ; native threads cannot use AVX state not preserved by FXSAVE64.
    mov rax,cr0
    and rax,~(4|8)         ; EM=0 TS=0
    or eax,0x22            ; MP=1 NE=1
    mov cr0,rax
    mov rax,cr4
    and rax,~(1<<18)
    or eax,(1<<9)|(1<<10)
    mov cr4,rax
    fninit
    ldmxcsr [sched_mxcsr]
%assign sx 0
%rep 16
    pxor xmm%+sx,xmm%+sx
%assign sx sx+1
%endrep
    fxsave64 [kt_fx_clean]
    mov rsi,kt_fx_clean
    mov edi,kt_fx
    mov ecx,64
    rep movsq
    mov ebx,1
.guards:
    imul eax,ebx,KT_STRIDE
    add eax,kt_stack_area-KT_STRIDE
    mov rdi,rax
    shr eax,12
    mov qword [ROOT_PT+0x3000+rax*8],0
    invlpg [rdi]
    add edi,KT_STRIDE
    mov [kt_top+rbx*8],rdi
    inc ebx
    cmp ebx,KTHREAD_SLOTS
    jb .guards
    mov qword [kt_top],stack_top
    mov qword [kt_id],1
    mov byte [kt_state],KT_RUNNING
    mov byte [kt_quantum],2
    mov ebx,1
    mov rdi,scheduler_idle
    xor esi,esi
    xor edx,edx
    mov qword [kt_id+8],2
    call kt_seed
    mov byte [sched_live],1
    LOG msg_sched
%ifdef KERNEL_V05_TEST
    call kernel_v05_begin
%endif
    pop rbx
    popfq
    ret

; RBX=free slot>=1; RDI=procedure, RSI=argument, EDX=priority (0..2).
; Construct exactly the frame popped by irq_common/iretq. Hardware also pushes
; SS:RSP in 64-bit mode for same-CPL interrupts. Entry shim calls our routine.
kt_seed:
    mov r8,rdi
    mov r9,rsi
    inc edx
    mov [kt_quantum+rbx],dl
    mov r10,[kt_top+rbx*8]
    lea r11,[r10-176]          ; 15 GP regs + vector/error + 5-qword HW frame
    mov rdi,r11
    xor eax,eax
    mov ecx,22
    rep stosq
    mov [r11+24],r8            ; r12 = entry
    mov [r11+72],r9            ; rdi = argument
    mov qword [r11+136],kt_bootstrap
    mov qword [r11+144],CODE64
    mov qword [r11+152],0x202
    mov [r11+160],r10
    mov qword [r11+168],DATA64
    mov [kt_frame+rbx*8],r11
    mov edi,ebx
    shl edi,9
    add edi,kt_fx
    mov esi,kt_fx_clean
    mov ecx,64
    rep movsq
    mov qword [kt_time+rbx*8],0
    mov qword [kt_tls+rbx*8],0
    mov qword [kt_joined+rbx*8],0
    mov qword [kt_join_result+rbx*8],0
    mov qword [kt_exit_code+rbx*8],0
    mov byte [kt_state+rbx],KT_READY
    ret
kt_bootstrap:
    cld
    call r12                   ; stack 16-aligned before normal SysV-style call
    mov rdi,rax
    jmp kthread_exit

; RDI=trusted kernel entry, RSI=argument, EDX=priority 0..2.
; RAX=new monotonically increasing TID or zero on error/table full/exhaustion.
kthread_create:
    test rdi,rdi
    jz .bad
    cmp edx,2
    ja .bad
    pushfq
    cli
    push rbx
    mov ebx,2
.scan:
    cmp byte [kt_state+rbx],KT_FREE
    je .found
    inc ebx
    cmp ebx,KTHREAD_SLOTS
    jb .scan
.no:
    xor eax,eax
    jmp .out
.found:
    mov rax,[sched_next_tid]
    test rax,rax
    jz .no                     ; do not wrap and accidentally reuse public IDs
    inc qword [sched_next_tid]
    mov [kt_id+rbx*8],rax
    call kt_seed
    mov rax,[kt_id+rbx*8]
.out:
    pop rbx
    popfq
    ret
.bad:
    xor eax,eax
    ret

scheduler_idle:
    sti
    hlt
    jmp scheduler_idle

; Should only be called by desktop with interrupts off after input_pending.
; One PIT tick is the deadline for clock/preview polling. Keyboard and mouse
; IRQs wake it immediately. With no other work, a real idle thread runs HLT.
scheduler_desktop_wait:
    mov rax,[ticks]
    inc rax
    mov [kt_wake],rax
    mov byte [kt_state],KT_INPUT
    int 0x81
    ret
kthread_yield:
    int 0x81
    ret
; RDI = ticks relative to now, restricted to signed half-range for wrap-safe
; deadline checking. Zero yields without sleeping.
kthread_sleep:
    test rdi,rdi
    jz kthread_yield
    js .done
    pushfq
    cli
    mov eax,[sched_current]
    add rdi,[ticks]
    mov [kt_wake+rax*8],rdi
    mov byte [kt_state+rax],KT_SLEEP
    int 0x81
    popfq
.done:
    ret

; RDI=TID, returns EAX=1 and RDX=exit status, else EAX=0.
; Multiple joiners may observe one exit. A separate reap releases a dead slot.
; Joins on self, idle and desktop are rejected. Cyclic waits are caller errors.
kthread_join:
    pushfq
    cli
    call kt_lookup
    cmp eax,2
    jl .no
    mov ecx,[sched_current]
    cmp ecx,eax
    je .no
    cmp byte [kt_state+rax],KT_DEAD
    je .dead
    mov [kt_joined+rcx*8],rdi
    mov byte [kt_state+rcx],KT_JOIN
    int 0x81
    mov ecx,[sched_current]
    mov rdx,[kt_join_result+rcx*8]
    jmp .yes
.dead:
    mov rdx,[kt_exit_code+rax*8]
.yes:
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret

; RDI=TID. Internal lookup, IRQs off. EAX=slot or -1.
kt_lookup:
    xor eax,eax
.scan:
    cmp byte [kt_state+rax],KT_FREE
    je .next
    cmp [kt_id+rax*8],rdi
    je .done
.next:
    inc eax
    cmp eax,KTHREAD_SLOTS
    jb .scan
    mov eax,-1
.done:
    ret
kthread_reap:
    pushfq
    cli
    call kt_lookup
    cmp eax,2
    jl .no
    cmp byte [kt_state+rax],KT_DEAD
    jne .no
    mov byte [kt_state+rax],KT_FREE
    mov eax,1
    jmp .out
.no:
    xor eax,eax
.out:
    popfq
    ret
kthread_exit:
    cli
    mov eax,[sched_current]
    cmp eax,2
    jb .invalid
    mov [kt_exit_code+rax*8],rdi
    mov rcx,[kt_id+rax*8]
    mov byte [kt_state+rax],KT_DEAD
    xor edx,edx
.scan:
    cmp byte [kt_state+rdx],KT_JOIN
    jne .next
    cmp [kt_joined+rdx*8],rcx
    jne .next
    mov [kt_join_result+rdx*8],rdi
    mov qword [kt_joined+rdx*8],0
    mov byte [kt_state+rdx],KT_READY
.next:
    inc edx
    cmp edx,KTHREAD_SLOTS
    jb .scan
    int 0x81
.invalid:
    mov esi,msg_bad_thread
    jmp panic

; RAX points to current thread's one private native TLS cell.
kthread_tls:
    mov eax,[sched_current]
    lea rax,[kt_tls+rax*8]
    ret

; RDI=current saved GP/IRET frame, ESI=vector. GP registers already saved.
; EOI has been sent for hardware IRQs. Return RAX=selected frame. Vector 81h
; is a privileged-only software gate: never EOI for it. No nested IRQ here.
scheduler_interrupt:
    mov rax,rdi
    mov ecx,[sched_current]
    mov [kt_frame+rcx*8],rdi
    cmp esi,32
    je .tick
    cmp esi,0x81
    je .select
    cmp esi,33
    je .input
    cmp esi,44
    jne .return
.input:
    cmp byte [kt_state],KT_INPUT
    jne .return
    mov byte [kt_state],KT_READY
    cmp ecx,1                  ; preempt idle only for input
    je .select
    ret
.tick:
    inc qword [kt_time+rcx*8]
    xor edx,edx
    mov r8,[ticks]
.wake:
    mov r9b,[kt_state+rdx]
    cmp r9b,KT_SLEEP
    je .deadline
    cmp r9b,KT_INPUT
    jne .next_wake
.deadline:
    mov r9,r8
    sub r9,[kt_wake+rdx*8]
    js .next_wake
    mov byte [kt_state+rdx],KT_READY
.next_wake:
    inc edx
    cmp edx,KTHREAD_SLOTS
    jb .wake
    dec byte [sched_left]
    jnz .return
.select:
    cmp byte [kt_state+rcx],KT_RUNNING
    jne .scan_ready
    mov byte [kt_state+rcx],KT_READY
.scan_ready:
    mov edx,ecx
    mov r8d,KTHREAD_SLOTS
.scan:
    inc edx
    and edx,KTHREAD_SLOTS-1
    cmp edx,1
    je .skip
    cmp byte [kt_state+rdx],KT_READY
    je .chosen
.skip:
    dec r8d
    jnz .scan
    mov edx,1
.chosen:
    mov byte [kt_state+rdx],KT_RUNNING
    mov r8b,[kt_quantum+rdx]
    mov [sched_left],r8b
    cmp edx,ecx
    je .return
%ifdef KERNEL_V05_TEST
    call kernel_v05_trace       ; preserves selection state
%endif
    shl ecx,9
    fxsave64 [kt_fx+rcx]
    mov ecx,edx
    shl ecx,9
    fxrstor64 [kt_fx+rcx]
    mov [sched_current],edx
    mov rcx,[kt_top+rdx*8]
    mov [tss64+4],rcx
    mov rax,[kt_frame+rdx*8]
.return:
    ret

msg_sched db 'Scheduler: preemptive PIT, single CPU, kernel threads',0
msg_bad_thread db 'Invalid kernel thread exit',0
%ifdef KERNEL_V05_TEST
%include "tests/kernel_v05_probe.asm"
%endif

; Pause a READY kernel worker or the caller itself. Already waiting/sleeping
; threads are rejected instead of losing their underlying wait reason.
; RDI=TID, EAX=1 on success. A suspended thread cannot run until resumed.
kthread_suspend:
    pushfq
    cli
    call kt_lookup
    cmp eax,2
    jl .no
    cmp byte [kt_state+rax],KT_READY
    je .park
    cmp eax,[sched_current]
    jne .no
    cmp byte [kt_state+rax],KT_RUNNING
    jne .no
.park:
    mov byte [kt_state+rax],KT_PAUSED
    cmp eax,[sched_current]
    jne .ok
    int 0x81
.ok:
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret
kthread_resume:
    pushfq
    cli
    call kt_lookup
    cmp eax,2
    jl .no
    cmp byte [kt_state+rax],KT_PAUSED
    jne .no
    mov byte [kt_state+rax],KT_READY
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret
