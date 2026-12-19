; Bounded priority bias with aging. One round starts at the next runnable
; slot. Waiting one round adds one point; priority adds at most 8 points.
rt_rr dd 0
rt_rounds dq 0
rt_overlap dq 0
rt_parallel_mask dd 0
rt_max_parallel dd 0
rt_preemptions dq 0
rt_cpu_time dq 0
rt_fault_label db 'User fault vector=',0
rt_ip_label db 'User RIP=',0
rt_addr_label db 'User address=',0

rt_poll:
%ifdef RUNTIME_TEST
    call rt_probe
%endif
    mov byte [rt_work],0
    cmp dword [rt_count],0
    je .return
    pusha
    call rt_wake
    xor r14d,r14d
    xor r15d,r15d
    mov ebp,rt_cpus
.select:
    mov qword [rbp+C_CURRENT],0
    xor r10d,r10d
    xor r11d,r11d
    mov ecx,[rt_rr]
    mov edx,MAX_THREAD
.scan:
    mov rax,[rt_threads+rcx*8]
    test eax,eax
    jz .next
    cmp dword [rax+T_STATE],READY
    jne .next
    cmp dword [rax+T_PAUSE],0
    jne .next
    mov edi,[rax+T_AFF]
    cmp edi,-1
    je .eligible
    cmp edi,r14d
    jne .next
.eligible:
    mov esi,[rax+T_PRIORITY]
    mov edi,[rax+T_PROC]
    add esi,[rdi+P_PRIORITY]
    lea esi,[rsi*2+1]
    add esi,[rax+T_AGE]
    cmp esi,r10d
    jbe .next
    mov r10d,esi
    mov r11d,eax
.next:
    inc ecx
    and ecx,MAX_THREAD-1
    dec edx
    jnz .scan
    test r11d,r11d
    jz .more
    mov [rbp+C_CURRENT],r11
    mov eax,[r11+T_IDX]
    inc eax
    and eax,MAX_THREAD-1
    mov [rt_rr],eax
    mov [r11+T_CPU],r14d
    bts [r11+T_CPU_MASK],r14d
    mov dword [r11+T_STATE],RUNNING
    mov dword [r11+T_AGE],0
    inc dword [r11+T_RUNS]
    mov eax,[r11+T_PROC]
    mov dword [rax+P_STATE],RUNNING
    inc r15d
.more:
    add ebp,CPU_SIZE
    inc r14d
    cmp r14d,[rt_online]
    jb .select
    test r15d,r15d
    jz .idle
    inc qword [rt_rounds]
    cmp r15d,[rt_peak]
    jbe .launch
    mov [rt_peak],r15d
.launch:
    ; From this point until the barrier no thread slot or mapping changes.
    pushfq
    cli
    mov byte [rt_batch],1
%ifdef RT_SMP
    mov r14d,1
.kick:
    cmp r14d,[rt_online]
    jae .bsp
    imul ebx,r14d,CPU_SIZE
    add ebx,rt_cpus
    cmp qword [rbx+C_CURRENT],0
    je .skip
    mov eax,1
    xchg [rbx+C_BUSY],eax
    mov eax,[rbx+C_ID]
    mov edx,CPU_KICK
    call rt_ipi
.skip:
    inc r14d
    jmp .kick
%endif
.bsp:
    mov ebx,rt_cpus
    cmp qword [rbx+C_CURRENT],0
    je .barrier
    call rt_enter
.barrier:
%ifdef RT_SMP
    mov r14d,1
.wait:
    cmp r14d,[rt_online]
    jae .all
    imul ebx,r14d,CPU_SIZE
    add ebx,rt_cpus
    cmp dword [rbx+C_BUSY],0
    je .done
    ; IF was clear during the condition check. STI/HLT cannot miss IPI
    ; delivery in the gap. A periodic PIT can recover a lost kick.
    sti
    hlt
    cli
    cmp dword [rbx+C_BUSY],0
    je .done
    mov eax,[rbx+C_ID]
    mov edx,CPU_KICK
    call rt_ipi
    jmp .wait
.done:
    inc r14d
    jmp .wait
%endif
.all:
    mfence
    mov byte [rt_batch],0
    popfq
    cmp r15d,2
    jb .services
    call rt_measure_overlap
.services:
    mov r14d,rt_cpus
    xor r15d,r15d
.service:
    mov r12,[r14+C_CURRENT]
    test r12d,r12d
    jz .next_service
    mov qword [r14+C_CURRENT],0
    mov ebx,[r12+T_PROC]
    mov rax,[r14+C_EXIT]
    sub rax,[r14+C_ENTRY]
    add [rbx+P_CYCLES],rax
    add [rt_cpu_time],rax
    cmp dword [rbx+P_STATE],TERMINATED
    je .next_service
    mov [build_proc],rbx
    mov dword [rbx+P_STATE],READY
    mov dword [r12+T_STATE],READY
    mov rbp,[r12+T_FRAME]
    mov rax,[rbp+F_RSP]
    shr rax,47
    jnz .bad_sp
    mov rax,[rbp+F_RIP]
    shr rax,47
    jnz .bad_sp
    ; No guest IOPL, NT, VM, RF or AC on IRET. TF is debugger controlled.
    and qword [rbp+F_FLAGS],0xcd5
    or qword [rbp+F_FLAGS],0x202
    mov qword [rbp+F_CS],0x2b
    mov qword [rbp+F_SS],0x23
    mov eax,[rbp+F_VECTOR]
    cmp eax,0x80
    je .sys
    cmp eax,32
    jb .fault
    cmp eax,32
    je .timed
    cmp eax,CPU_TIMER
    jne .next_service
.timed:
    inc qword [rt_preemptions]
    inc dword [r12+T_PREEMPT]
    inc dword [r14+C_TICKS]
    inc qword [r12+T_TICKS]
    inc qword [rbx+P_TICKS]
    jmp .next_service
.bad_sp:
    mov eax,13
.fault:
    mov [rt_last_vec],eax
    mov [r12+T_FAULT],eax
    mov esi,rt_fault_label
    call log_hex
    mov rax,[rbp+F_RIP]
    mov [rt_last_ip],rax
    mov esi,rt_ip_label
    call log_hex
    mov rax,[r12+T_CR2]
    mov [rt_last_addr],rax
    mov esi,rt_addr_label
    call log_hex
    inc qword [rt_total_faults]
    mov edi,[r12+T_FAULT]
    add edi,128
    call rt_kill
    jmp .next_service
.sys:
    push r14
    push r15
    call rt_syscall
    pop r15
    pop r14
    cmp dword [r12+T_STATE],TERMINATED
    je .next_service
    mov [rbp+F_RAX],rax
.next_service:
    add r14d,CPU_SIZE
    inc r15d
    cmp r15d,[rt_online]
    jb .service
    mov byte [rt_work],1
.idle:
    call rt_collect
    popa
.return:
    ret

; Count ranges that overlap a common instant in the TSC domain. One
; record per CPU per round, no inference from the configured CPU count.
rt_measure_overlap:
    mov rsi,rt_cpus
    mov ecx,[rt_online]
.start:
    cmp qword [rsi+C_CURRENT],0
    je .next
    mov rax,[rsi+C_ENTRY]
    xor edx,edx
    xor edi,edi
    mov r8d,rt_cpus
    xor r9d,r9d
.candidate:
    cmp qword [r8+C_CURRENT],0
    je .skip
    cmp [r8+C_ENTRY],rax
    ja .skip
    cmp [r8+C_EXIT],rax
    jbe .skip
    inc edi
    bts edx,r9d
.skip:
    add r8d,CPU_SIZE
    inc r9d
    cmp r9d,[rt_online]
    jb .candidate
    cmp edi,2
    jb .next
    or [rt_parallel_mask],edx
    inc qword [rt_overlap]
    cmp edi,[rt_max_parallel]
    jbe .next
    mov [rt_max_parallel],edi
.next:
    add esi,CPU_SIZE
    dec ecx
    jnz .start
    ret

; Re-evaluate only waited-for objects. No spinning by blocked guests.
rt_wake:
    xor r13d,r13d
.loop:
    mov r12,[rt_threads+r13*8]
    test r12d,r12d
    jz .next
    mov ebx,[r12+T_PROC]
    mov rbp,[r12+T_FRAME]
    cmp dword [r12+T_STATE],READY
    je .age
    cmp dword [r12+T_STATE],SLEEPING
    jne .blocked
    mov rax,[ticks]
    sub rax,[r12+T_WAKE]
    js .next
    xor eax,eax
    jmp .ready
.blocked:
    cmp dword [r12+T_STATE],BLOCKED
    jne .next
    mov eax,[r12+T_WAIT]
    mov edi,[r12+T_KEY]
    cmp eax,W_JOIN
    je .join
    cmp eax,W_WAIT
    je .wait
    cmp eax,W_IPC
    je .recv
    cmp eax,W_WINTHREAD
    je .win
    cmp eax,W_SYNC
    jne .next
    call rt_sync_acquire
    cmp rax,-11
    je .next
    jmp .ready
.win:
    call rt_tid
    test eax,eax
    jz .stale
    cmp dword [rax+T_STATE],TERMINATED
    jne .next
    xor eax,eax
    jmp .ready
.stale:
    mov eax,-1
    jmp .ready
.wait:
    call rt_wait_child
    cmp rax,-11
    je .next
    jmp .ready
.join:
    call rt_join_thread
    cmp rax,-11
    je .next
    jmp .ready
.recv:
    cmp dword [rbx+P_HASMSG],0
    je .next
    mov rax,[rbx+P_MSG]
    mov dword [rbx+P_HASMSG],0
.ready:
    mov [rbp+F_RAX],rax
    mov dword [r12+T_STATE],READY
    mov dword [r12+T_WAIT],0
.age:
    cmp dword [r12+T_AGE],0x7fff
    jae .next
    inc dword [r12+T_AGE]
.next:
    inc r13d
    cmp r13d,MAX_THREAD
    jb .loop
    ret
