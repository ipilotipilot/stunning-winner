; UI is single-owner: workers do arithmetic only and return RAX to the kernel.
; Terminal formats a snapshot without calling the renderer from a worker.
term_cmd_threads:
    mov esi,.header
    call term_puts
    xor ebx,ebx
.loop:
    pushfq
    cli
    movzx ebp,byte [kt_state+rbx]
    mov r12,[kt_id+rbx*8]
    mov r13,[kt_time+rbx*8]
    mov r14,[kt_exit_code+rbx*8]
    popfq
    test ebp,ebp
    jz .next
    mov rcx,r12
    call term_num
    mov al,' '
    call term_emit
    mov esi,[.states+rbp*4]
    call term_append
    mov al,' '
    call term_emit
    mov rcx,r13
    call term_num
    cmp ebp,KT_DEAD
    jne .endline
    mov al,' '
    call term_emit
    mov rcx,r14
    call term_num
.endline:
    call term_newline
.next:
    inc ebx
    cmp ebx,KTHREAD_SLOTS
    jb .loop
    ret
.header db 'TID STATE PIT-TICKS [EXIT]',0
.states dd .free,.ready,.running,.sleep,.join,.dead,.input,.paused
.free db 'free',0
.ready db 'ready',0
.running db 'running',0
.sleep db 'sleeping',0
.join db 'join-wait',0
.dead db 'terminated',0
.input db 'input-wait',0
.paused db 'suspended',0

term_cmd_thread_demo:
    pushfq
    cli
    xor ebx,ebx
.old:
    mov rdi,[.tids+rbx*8]
    call kt_lookup
    cmp eax,2
    jl .next_old
    cmp byte [kt_state+rax],KT_DEAD
    jne .already
    call kthread_reap            ; only reap our own recorded demo handles
.next_old:
    inc ebx
    cmp ebx,2
    jb .old
    xor ecx,ecx
    mov eax,2
.space:
    cmp byte [kt_state+rax],KT_FREE
    jne .next
    inc ecx
.next:
    inc eax
    cmp eax,KTHREAD_SLOTS
    jb .space
    cmp ecx,2
    jb .full
    mov rax,[sched_next_tid]
    test rax,rax
    jz .full
    cmp rax,-1
    je .full
    mov edi,.sum
    xor esi,esi
    xor edx,edx
    call kthread_create
    mov [.tids],rax
    mov edi,.fib
    xor esi,esi
    xor edx,edx
    call kthread_create
    mov [.tids+8],rax
    popfq
    mov esi,.started
    jmp term_puts
.already:
    popfq
    mov esi,.busy
    jmp term_puts
.full:
    popfq
    mov esi,.no_room
    jmp term_puts
; Compute reproducible results repeatedly for a bounded *CPU-time* interval.
; No blocking/yield instructions: only IRQ0 can take the CPU from these loops.
.sum:
    mov ebx,[sched_current]
.repeat_sum:
    xor eax,eax
    mov ecx,1000
.add:
    add eax,ecx
    dec ecx
    jnz .add
    cmp qword [kt_time+rbx*8],20
    jb .repeat_sum
    ret                         ; 1+...+1000 = 500500
.fib:
    mov ebx,[sched_current]
.repeat_fib:
    xor eax,eax
    mov edx,1
    mov ecx,46
.step:
    lea r8d,[rax+rdx]
    mov eax,edx
    mov edx,r8d
    dec ecx
    jnz .step
    cmp qword [kt_time+rbx*8],20
    jb .repeat_fib
    ret                         ; F(46) = 1836311903
align 8
.tids dq 0,0
.started db 'Started two CPU jobs. Inspect with threads.',0
.busy db 'Previous demo still running.',0
.no_room db 'Not enough kernel thread slots or TIDs.',0
