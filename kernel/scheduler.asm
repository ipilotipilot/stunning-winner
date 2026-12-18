; Single-CPU, preemptive PIT scheduler. Runnable objects form a circular list.
%define MYOS_P2_KTHREAD_SNAPSHOT 1
%define KT_READY 1
%define KT_RUNNING 2
%define KT_SLEEP 3
%define KT_JOIN 4
%define KT_DEAD 5
%define KT_INPUT 6
%define KT_PAUSED 7
%define KT_SYNC 8
%define KT_STACK 8192
%define KT_STRIDE 12288   ; one unmapped guard below two owned pages
%define KT_REGION 0x100000000
struc tcb
 .fx: resb 512
 .next: resq 1
 .prev: resq 1
 .frame: resq 1
 .top: resq 1
 .id: resq 1
 .time: resq 1
 .wake: resq 1
 .joined: resq 1
 .result: resq 1
 .exit: resq 1
 .tls: resq 1
 .waitnext: resq 1
 .process: resq 1               ; 0 for ordinary kernel workers
 .state: resb 1
 .quantum: resb 1
endstruc
section .bss
alignb 16
kt_boot resb tcb_size
alignb 16
kt_fx_clean resb 512
section .text
sched_next_tid dq 2
sched_current dq kt_boot
sched_idle_ptr dq 0
sched_count dq 1
sched_left db 2
sched_live db 0
align 4
sched_mxcsr dd 0x1f80

scheduler_init:
    pushfq
    cli
    push rbx
    call p3_acpi_init
%ifdef AP_VERIFY_P5
    call p5_ap_verify       ; explicit BIOS laboratory image only, before scheduler lives
%endif
    mov rax,cr0
    and rax,~(4|8)
    or eax,0x22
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
    fxsave64 [kt_boot+tcb.fx]
    mov qword [kt_boot+tcb.next],kt_boot
    mov qword [kt_boot+tcb.prev],kt_boot
    mov qword [kt_boot+tcb.top],stack_top
    mov qword [kt_boot+tcb.id],1
    mov byte [kt_boot+tcb.state],KT_RUNNING
    mov byte [kt_boot+tcb.quantum],2
    mov edi,scheduler_idle
    xor esi,esi
    xor edx,edx
    call kthread_create
    test rax,rax
    jz memory_failed
    mov rax,[kt_boot+tcb.next]
    mov [sched_idle_ptr],rax
%ifdef RUNTIME
    call rt_init
%endif
    mov byte [sched_live],1
    LOG msg_sched
%ifdef KERNEL_V05_TEST
    call kernel_v05_begin
%endif
%ifdef KERNEL_P3_TEST
    mov edi,p3_span_test_entry
    xor esi,esi
    xor edx,edx
    call kthread_create
%endif
%ifdef KPROCESS_P2_TEST
    mov edi,p2_process_probe
    xor esi,esi
    xor edx,edx
    call kthread_create
%endif
%ifdef KERNEL_P2_TEST
    mov edi,p2_probe
    xor esi,esi
    xor edx,edx
    call kthread_create
%endif
    pop rbx
    popfq
    ret

; RDI = trusted kernel procedure; RSI = argument; EDX = priority (0..2).
; Allocate TCB (including FXSAVE area) and two physical pages. The list is
; sorted by stack VA and doubles as the stack arena's free-range index.
kthread_create:
    test rdi,rdi
    jz .bad
    cmp edx,2
    ja .bad
    pushfq
    cli
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12,rdi
    mov r13,rsi
    lea r14d,[rdx+1]
    cmp qword [sched_next_tid],0
    je .no
    mov edi,tcb_size
    call kmalloc
    test rax,rax
    jz .no
    mov rbx,rax
    mov rdi,rax
    mov ecx,tcb_size
    xor eax,eax
    rep stosb
    mov rbp,KT_REGION+KT_STRIDE
    mov r15d,kt_boot
.findgap:
    mov rcx,[r15+tcb.next]
    cmp rcx,kt_boot
    je .gap
    cmp rbp,[rcx+tcb.top]
    jb .gap
    add rbp,KT_STRIDE
    mov r15,rcx
    jmp .findgap
.gap:
    mov [rbx+tcb.top],rbp
    lea rdi,[rbp-KT_STACK]
    call kt_page
    test eax,eax
    jz .free
    lea rdi,[rbp-4096]
    call kt_page
    test eax,eax
    jnz .seed
    lea rdi,[rbp-KT_STACK]
    call kt_drop_page
.free:
    mov rdi,rbx
    call kfree
.no:
    xor eax,eax
    jmp .out
.seed:
    mov rdi,rbx
    mov esi,kt_fx_clean
    mov ecx,64
    rep movsq
    lea r11,[rbp-176]
    mov rdi,r11
    xor eax,eax
    mov ecx,22
    rep stosq
    mov [r11+24],r12
    mov [r11+72],r13
    mov qword [r11+136],kt_bootstrap
    mov qword [r11+144],CODE64
    mov qword [r11+152],0x202
    mov [r11+160],rbp
    mov qword [r11+168],DATA64
    mov [rbx+tcb.frame],r11
    mov [rbx+tcb.quantum],r14b
    mov byte [rbx+tcb.state],KT_READY
    mov rax,[sched_next_tid]
    mov [rbx+tcb.id],rax
    inc qword [sched_next_tid]
    mov rcx,[r15+tcb.next]
    mov [rbx+tcb.next],rcx
    mov [rbx+tcb.prev],r15
    mov [rcx+tcb.prev],rbx
    mov [r15+tcb.next],rbx
    inc qword [sched_count]
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    popfq
    ret
.bad:
    xor eax,eax
    ret

; Kernel stack data pages (private VA, supervisor RW, NX where available).
kt_page:
    push rdi
    call pmm_alloc
    pop rdi
    test rax,rax
    jz .done
    push rax
    mov rsi,rax
    mov edx,2
    call vmm_map
    pop rdi
    test eax,eax
    jnz .done
    call pmm_release
    xor eax,eax
.done:
    ret
kt_drop_page:
    call vmm_unmap
    test rax,rax
    jz memory_failed
    mov rdi,rax
    call pmm_release
    test eax,eax
    jz memory_failed
    ret

kt_bootstrap:
    cld
    call r12
    mov rdi,rax
    jmp kthread_exit
scheduler_idle:
    sti
    hlt
    jmp scheduler_idle
scheduler_desktop_wait:
    mov rax,[ticks]
    inc rax
    mov [kt_boot+tcb.wake],rax
    mov byte [kt_boot+tcb.state],KT_INPUT
    int 0x81
    ret
kthread_yield:
    int 0x81
    ret
kthread_sleep:
    test rdi,rdi
    jz kthread_yield
    js .done
    pushfq
    cli
    mov rax,[sched_current]
    add rdi,[ticks]
    mov [rax+tcb.wake],rdi
    mov byte [rax+tcb.state],KT_SLEEP
    int 0x81
    popfq
.done:
    ret

; ONLY use the returned pointer while IRQs remain disabled. RDI=TID, RAX=TCB|0.
kt_lookup:
    mov eax,kt_boot
.scan:
    cmp [rax+tcb.id],rdi
    je .done
    mov rax,[rax+tcb.next]
    cmp rax,kt_boot
    jne .scan
    xor eax,eax
.done:
    ret
; Worker-only lookup protects desktop & idle from shell manipulations.
kt_worker:
    cmp rdi,3
    jae kt_lookup
    xor eax,eax
    ret

kthread_join:
    pushfq
    cli
    call kt_worker
    test rax,rax
    jz .no
    mov rcx,[sched_current]
    cmp rcx,rax
    je .no
    cmp byte [rax+tcb.state],KT_DEAD
    je .dead
    mov [rcx+tcb.joined],rdi
    mov byte [rcx+tcb.state],KT_JOIN
    int 0x81
    mov rcx,[sched_current]
    mov rdx,[rcx+tcb.result]
    jmp .yes
.dead:
    mov rdx,[rax+tcb.exit]
.yes:
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret
kthread_reap:
    pushfq
    cli
    push rbx
    call kt_worker
    test rax,rax
    jz .no
    cmp byte [rax+tcb.state],KT_DEAD
    jne .no
    mov rbx,rax
    mov rax,[rbx+tcb.prev]
    mov rcx,[rbx+tcb.next]
    mov [rax+tcb.next],rcx
    mov [rcx+tcb.prev],rax
    dec qword [sched_count]
    mov rdi,[rbx+tcb.process]
    test rdi,rdi
    jz .stacks
    call kprocess_destroy
.stacks:
    mov rdi,[rbx+tcb.top]
    sub rdi,4096
    call kt_drop_page
    mov rdi,[rbx+tcb.top]
    sub rdi,8192
    call kt_drop_page
    mov rdi,rbx
    call kfree
    jmp .out
.no:
    xor eax,eax
.out:
    pop rbx
    popfq
    ret
kthread_exit:
    cli
    mov rax,[sched_current]
    mov rcx,[rax+tcb.id]
    cmp rcx,3
    jb .invalid
    call kt_publish_exit
    int 0x81
.invalid:
    mov esi,msg_bad_thread
    jmp panic

; RAX=target TCB, RCX=its TID, RDI=status. Caller holds the UP IRQ guard.
kt_publish_exit:
    mov [rax+tcb.exit],rdi
    mov byte [rax+tcb.state],KT_DEAD
    mov edx,kt_boot
.scan:
    cmp byte [rdx+tcb.state],KT_JOIN
    jne .next
    cmp [rdx+tcb.joined],rcx
    jne .next
    mov [rdx+tcb.result],rdi
    mov qword [rdx+tcb.joined],0
    mov byte [rdx+tcb.state],KT_READY
.next:
    mov rdx,[rdx+tcb.next]
    cmp rdx,kt_boot
    jne .scan
    ret

kthread_tls:
    mov rax,[sched_current]
    add rax,tcb.tls
    ret
; Copy a bounded list to caller-owned kernel memory with a single IRQ guard.
; RDI=buffer, RSI=row capacity, RAX=returned rows. Null returns zero.
kprocess_snapshot:
    mov r8d,1
    jmp ks_snapshot
kthread_snapshot:
    xor r8d,r8d
ks_snapshot:
    pushfq
    cli
    xor eax,eax
    test rdi,rdi
    jz .done
    mov edx,kt_boot
.loop:
    cmp rax,rsi
    jae .done
    test r8d,r8d
    jz .copy
    cmp qword [rdx+tcb.process],0
    je .next
.copy:
    mov rcx,[rdx+tcb.id]
    mov [rdi],rcx
    movzx ecx,byte [rdx+tcb.state]
    mov [rdi+8],rcx
    mov rcx,[rdx+tcb.time]
    mov [rdi+16],rcx
    mov rcx,[rdx+tcb.exit]
    mov [rdi+24],rcx
    add rdi,32
    inc rax
.next:
    mov rdx,[rdx+tcb.next]
    cmp rdx,kt_boot
    jne .loop
.done:
    popfq
    ret

scheduler_interrupt:
    mov rax,rdi
    mov rcx,[sched_current]
    mov [rcx+tcb.frame],rdi
    cmp esi,32
    je .tick
    cmp esi,0x81
    je .select
    cmp esi,33
    je .input
    cmp esi,44
    jne .return
.input:
    cmp byte [kt_boot+tcb.state],KT_INPUT
    jne .return
    mov byte [kt_boot+tcb.state],KT_READY
    cmp rcx,[sched_idle_ptr]
    je .select
    ret
.tick:
    inc qword [rcx+tcb.time]
    mov edx,kt_boot
    mov r8,[ticks]
.wake:
    mov r9b,[rdx+tcb.state]
    cmp r9b,KT_SLEEP
    je .deadline
    cmp r9b,KT_INPUT
    jne .next_wake
.deadline:
    mov r9,r8
    sub r9,[rdx+tcb.wake]
    js .next_wake
    mov byte [rdx+tcb.state],KT_READY
.next_wake:
    mov rdx,[rdx+tcb.next]
    cmp rdx,kt_boot
    jne .wake
    dec byte [sched_left]
    jnz .return
.select:
    cmp byte [rcx+tcb.state],KT_RUNNING
    jne .scan_ready
    mov byte [rcx+tcb.state],KT_READY
.scan_ready:
    mov rdx,rcx
.scan:
    mov rdx,[rdx+tcb.next]
    cmp rdx,[sched_idle_ptr]
    je .skip
    cmp byte [rdx+tcb.state],KT_READY
    je .chosen
.skip:
    cmp rcx,rdx
    jne .scan
    mov rdx,[sched_idle_ptr]
.chosen:
    mov byte [rdx+tcb.state],KT_RUNNING
    mov r8b,[rdx+tcb.quantum]
    mov [sched_left],r8b
    cmp rdx,rcx
    je .return
%ifdef KERNEL_V05_TEST
    call kernel_v05_trace
%endif
    fxsave64 [rcx+tcb.fx]
    fxrstor64 [rdx+tcb.fx]
    mov [sched_current],rdx
    mov eax,ROOT_PT
    mov r8,[rdx+tcb.process]
    test r8,r8
    jz .root
    mov rax,[r8]                 ; process record starts with private CR3
.root:
    mov r8,cr3
    cmp rax,r8
    je .stack
    mov cr3,rax
.stack:
    mov rcx,[rdx+tcb.top]
    mov [tss64+4],rcx
    mov rax,[rdx+tcb.frame]
.return:
    ret

kthread_suspend:
    pushfq
    cli
    call kt_worker
    test rax,rax
    jz .no
    cmp byte [rax+tcb.state],KT_READY
    je .park
    cmp rax,[sched_current]
    jne .no
    cmp byte [rax+tcb.state],KT_RUNNING
    jne .no
.park:
    mov byte [rax+tcb.state],KT_PAUSED
    cmp rax,[sched_current]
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
    call kt_worker
    test rax,rax
    jz .no
    cmp byte [rax+tcb.state],KT_PAUSED
    jne .no
    mov byte [rax+tcb.state],KT_READY
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret

msg_sched db 'Scheduler: preemptive PIT, single CPU, dynamic kernel threads',0
msg_bad_thread db 'Invalid kernel thread exit',0
%include "kernel/sync.asm"
%include "kernel/user.asm"
%ifdef KERNEL_V05_TEST
%include "tests/kernel_v05_probe.asm"
%endif
%ifdef KERNEL_P2_TEST
%include "tests/kernel_p2_probe.asm"
%endif

%ifdef KPROCESS_P2_TEST
%include "tests/process_p2_probe.asm"
%endif

%include "kernel/topology_p3.asm"

%ifdef KERNEL_P3_TEST
%include "tests/kernel_p3_probe.asm"
%endif

%ifdef AP_VERIFY_P5
%include "kernel/ap_verify_p5.asm"
%endif
