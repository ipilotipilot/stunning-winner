; UI is single-owner: workers do arithmetic only and return RAX to the kernel.
; Terminal formats a snapshot without calling the renderer from a worker.
term_cmd_ps:
    cmp dword [rt_count],0
    je .legacy
    call term_cmd_jobs
.legacy:
    mov r14d,1
    mov esi,term_thread_list.proc_head
    jmp term_thread_list
term_cmd_threads:
    cmp dword [rt_count],0
    je .legacy
    call sh_list_threads
.legacy:
    xor r14d,r14d
    mov esi,term_thread_list.header
term_thread_list:
    call term_puts
    ; The shell is the sole creator/reaper during this snapshot; use the live
    ; count and a temporary heap block, never a fixed display-size buffer.
    pushfq
    cli
    mov rdi,[sched_count]
    shl rdi,5
    call kmalloc
    test rax,rax
    jz .oom
    mov rbx,rax
    mov rdi,rax
    mov rsi,[sched_count]
    test r14d,r14d
    jz .all
    call kprocess_snapshot
    jmp .have
.all:
    call kthread_snapshot
.have:
    mov r15,rax
    popfq
    push rbx
    test r15,r15
    jz .freelist
.loop:
    mov r12,[rbx]
    mov rbp,[rbx+8]
    mov r13,[rbx+16]
    mov r14,[rbx+24]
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
    add rbx,32
    dec r15
    jnz .loop
.freelist:
    pop rdi
    jmp kfree
.oom:
    popfq
    mov esi,.memory
    jmp term_puts
.memory db 'Not enough memory for a thread snapshot.',0
.proc_head db 'PID STATE PIT-TICKS [EXIT]',0
.header db 'TID STATE PIT-TICKS [EXIT]',0
.states dd .free,.ready,.running,.sleep,.join,.dead,.input,.paused,.sync
.free db 'free',0
.ready db 'ready',0
.running db 'running',0
.sleep db 'sleeping',0
.join db 'join-wait',0
.dead db 'terminated',0
.input db 'input-wait',0
.paused db 'suspended',0
.sync db 'sync-wait',0

term_cmd_thread_demo:
    pushfq
    cli
    xor ebx,ebx
.old:
    mov rdi,[.tids+rbx*8]
    call kt_lookup
    test rax,rax
    jz .next_old
    cmp byte [rax+tcb.state],KT_DEAD
    jne .already
    call kthread_reap            ; only reap our own recorded demo handles
.next_old:
    inc ebx
    cmp ebx,2
    jb .old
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
    test rax,rax
    jz .full
    mov edi,.fib
    xor esi,esi
    xor edx,edx
    call kthread_create
    mov [.tids+8],rax
    test rax,rax
    jz .partial
    popfq
    mov esi,.started
    jmp term_puts
.partial:
    popfq
    mov esi,.one
    jmp term_puts
.one db 'Only the first CPU job started; out of resources.',0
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
    cmp qword [rbx+tcb.time],20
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
    cmp qword [rbx+tcb.time],20
    jb .repeat_fib
    ret                         ; F(46) = 1836311903
align 8
.tids dq 0,0
.started db 'Started two CPU jobs. Inspect with threads.',0
.busy db 'Previous demo still running.',0
.no_room db 'Insufficient memory or unavailable TID.',0

; Parse a complete decimal 64-bit TID (do not truncate at 65535).
term_thread_id:
    mov esi,[term_arg1]
    xor eax,eax
    cmp byte [rsi],0
    je .bad
.next:
    movzx ecx,byte [rsi]
    inc rsi
    test ecx,ecx
    jz .ok
    sub ecx,'0'
    cmp ecx,9
    ja .bad
    mov edx,10
    mul rdx
    test rdx,rdx
    jnz .bad
    add rax,rcx
    jc .bad
    jmp .next
.ok:
    mov rdi,rax
    clc
    ret
.bad:
    stc
    ret

%macro THREAD_CMD 2
term_cmd_%1:
    call term_thread_id
    jc term_usage
    call %2
    test eax,eax
    jz term_thread_refused
    mov esi,term_thread_done
    jmp term_puts
%endmacro
THREAD_CMD thread_pause, kthread_suspend
THREAD_CMD thread_resume, kthread_resume
THREAD_CMD thread_reap, kthread_reap
term_thread_refused:
    mov esi,.text
    jmp term_puts
.text db 'Invalid TID or thread state.',0
term_thread_done db 'Thread state updated.',0

term_cmd_proc_demo:
    mov edi,p2_native_demo
    mov esi,p2_native_end-p2_native_demo
    call kprocess_create
    test rax,rax
    jz .no
    mov rcx,rax
    mov esi,.started
    call term_append
    call term_num
    jmp term_newline
.no:
    mov esi,.failed
    jmp term_puts
.started db 'Started bundled native ELF64, PID ',0
.failed db 'Native ELF unavailable (NX required, or insufficient memory).',0
