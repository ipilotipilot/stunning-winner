; Preview 3 additions. UP interrupt gates clear IF; process mappings are
; immutable after publication. No caller-supplied physical address is used.
; R8=process record, RSI=user VA, RCX=positive byte count, EDX=write access.
; RAX=trusted direct-map address of first byte or zero (all-or-nothing).
; No endpoint arithmetic wraps: subtract base, bound offset, compare remaining.
p3_user_span:
    mov rax,UBASE
    mov r9,rsi
    sub r9,rax
    jb .bad
    test rcx,rcx
    jz .bad
    cmp r9,4096
    jae .stack
    test edx,edx
    jnz .bad
    mov r10,[r8+UIMAGE_BYTES]
    mov rax,[r8+UPTEXT]
    jmp .within
.stack:
    sub r9,7*4096
    jb .bad
    mov r10d,4096
    mov rax,[r8+UPSTACK]
.within:
    cmp r9,r10
    jae .bad
    sub r10,r9
    cmp rcx,r10
    ja .bad
    add rax,r9
    ret
.bad:
    xor eax,eax
    ret

; struct identity_v1: u64 pid; u32 uid,gid; u64 peer_pid; u64 rights.
; Unprivileged native processes use guest uid/gid=65534. No elevated token.
; Rights bit 0 means directed send/receive to an assigned peer only.
p3_sys_identity:
    mov r12,rcx
    mov r8,[rcx+tcb.process]
    mov rsi,[rbp+72]
    mov ecx,UIDS_SIZE
    mov edx,1
    call p3_user_span
    test rax,rax
    jz p3_sys_fault
    mov rcx,[r12+tcb.id]
    mov [rax],rcx
    mov rcx,[r8+UTOKEN_UID]       ; packed (u32 uid, u32 primary gid)
    mov [rax+8],rcx
    mov rcx,[r8+UPEER]
    mov [rax+16],rcx
    mov rcx,[r8+UTOKEN_CAPS]
    mov [rax+24],rcx
    mov eax,UIDS_SIZE
    jmp kprocess_syscall.store

; restrict(retained_mask): can only narrow the caller's current rights.
; Changing to an empty mask clears pending incoming bytes and prevents
; future sends in either direction. A datagram already delivered to the
; other endpoint remains the receiver's property. Serialized by the UP
; interrupt gate; a future SMP port must lock both endpoints consistently.
p4_sys_restrict:
    mov r8,[rcx+tcb.process]
    mov rax,[rbp+72]
    mov rdx,[r8+UTOKEN_CAPS]
    not rdx
    test rax,rdx
    jnz p3_sys_perm
    mov [r8+UTOKEN_CAPS],rax
    test al,UCAP_IPC
    jnz kprocess_syscall.store
    mov qword [r8+UMAIL_N],0
    lea rdi,[r8+UMAIL]
    mov ecx,UMAIL_MAX/8
    xor eax,eax
    rep stosq
    jmp kprocess_syscall.store

p3_sys_peer:
    mov rax,[rcx+tcb.process]
    mov rax,[rax+UPEER]
    jmp kprocess_syscall.store

; Directed nonblocking mailbox: send(peer, ptr, len). 1..64 payload bytes.
p3_sys_send:
    mov r12,[rcx+tcb.process]
    test byte [r12+UTOKEN_CAPS],UCAP_IPC
    jz p3_sys_perm
    mov r13,[rcx+tcb.id]
    mov rdi,[rbp+72]
    test rdi,rdi
    jz p3_sys_perm
    cmp rdi,[r12+UPEER]
    jne p3_sys_perm
    call kt_lookup
    test rax,rax
    jz p3_sys_closed
    cmp byte [rax+tcb.state],KT_DEAD
    je p3_sys_closed
    mov r14,[rax+tcb.process]
    test r14,r14
    jz p3_sys_closed
    cmp [r14+UPEER],r13
    jne p3_sys_perm
    test byte [r14+UTOKEN_CAPS],UCAP_IPC
    jz p3_sys_closed
    mov rcx,[rbp+88]
    test rcx,rcx
    jz p3_sys_size
    cmp rcx,UMAIL_MAX
    ja p3_sys_size
    cmp qword [r14+UMAIL_N],0
    jne p3_sys_again
    mov r8,r12
    mov rsi,[rbp+80]
    xor edx,edx
    call p3_user_span
    test rax,rax
    jz p3_sys_fault
    lea rdi,[r14+UMAIL]
    mov rsi,rax
    mov rax,rcx
    rep movsb
    mov [r14+UMAIL_N],rax
    jmp kprocess_syscall.store

; recv(ptr, capacity): consumes only on success. A pending message is
; deliverable even after the sender terminates; empty + closed returns EPIPE.
p3_sys_recv:
    mov r8,[rcx+tcb.process]
    test byte [r8+UTOKEN_CAPS],UCAP_IPC
    jz p3_sys_perm
    mov rdi,[r8+UPEER]
    test rdi,rdi
    jz p3_sys_perm
    mov rcx,[r8+UMAIL_N]
    test rcx,rcx
    jz .empty
    cmp [rbp+80],rcx
    jb p3_sys_size
    mov rsi,[rbp+72]
    mov edx,1
    call p3_user_span
    test rax,rax
    jz p3_sys_fault
    mov rdi,rax
    lea rsi,[r8+UMAIL]
    mov rax,rcx
    rep movsb
    mov qword [r8+UMAIL_N],0
    jmp kprocess_syscall.store
.empty:
    call kt_lookup
    test rax,rax
    jz p3_sys_closed
    cmp byte [rax+tcb.state],KT_DEAD
    je p3_sys_closed
    mov rdx,[rax+tcb.process]
    test rdx,rdx
    jz p3_sys_closed
    test byte [rdx+UTOKEN_CAPS],UCAP_IPC
    jz p3_sys_closed
p3_sys_again:
    mov rax,-11
    jmp kprocess_syscall.store
p3_sys_perm:
    mov rax,-1
    jmp kprocess_syscall.store
p3_sys_fault:
    mov rax,-14
    jmp kprocess_syscall.store
p3_sys_size:
    mov rax,-90
    jmp kprocess_syscall.store
p3_sys_closed:
    mov rax,-32
    jmp kprocess_syscall.store

align 8
p3_ipc_elf: incbin "apps/native/mailcheck.elf"
p3_ipc_end:
; Built-in activation: either two authorized peers are published atomically,
; or no process is left behind. No global, user-selectable rendezvous.
kprocess_create_pair:
    pushfq
    cli
    push r12
    push r13
    mov edi,p3_ipc_elf
    mov esi,p3_ipc_end-p3_ipc_elf
    call kprocess_create
    test rax,rax
    jz .finish
    mov r12,rax
    mov edi,p3_ipc_elf
    mov esi,p3_ipc_end-p3_ipc_elf
    call kprocess_create
    test rax,rax
    jz .undo
    mov r13,rax
    mov rdi,rax
    call kt_lookup
    mov rax,[rax+tcb.process]
    mov [rax+UPEER],r12
    mov qword [rax+UTOKEN_CAPS],UCAP_IPC
    mov rdi,r12
    call kt_lookup
    mov rax,[rax+tcb.process]
    mov [rax+UPEER],r13
    mov qword [rax+UTOKEN_CAPS],UCAP_IPC
    mov rax,r12
    mov rdx,r13
    jmp .finish
.undo:
    mov rdi,r12
    call kt_lookup
    mov byte [rax+tcb.state],KT_DEAD   ; never ran; no observer, IRQs still off
    call kthread_reap
    xor eax,eax
.finish:
    pop r13
    pop r12
    popfq
    ret

; Ring-0 process management API. User syscalls cannot terminate another PID.
; Never cancel blocked kernel workers or unlink a task from a synchronization
; queue. Current user processes only run, yield, or are paused explicitly.
kprocess_cancel:
    pushfq
    cli
    call kt_worker
    test rax,rax
    jz .no
    cmp rax,[sched_current]
    je .no
    cmp qword [rax+tcb.process],0
    je .no
    cmp byte [rax+tcb.state],KT_READY
    je .ok
    cmp byte [rax+tcb.state],KT_PAUSED
    jne .no
.ok:
    mov rcx,[rax+tcb.id]
    mov edi,143
    call kt_publish_exit
    mov eax,1
    popfq
    ret
.no: xor eax,eax
    popfq
    ret

%if STAGE >= 5
term_cmd_proc_kill:
    call term_thread_id
    jc term_usage
    call sh_try_kill
    jnc .done
    call kprocess_cancel
    test eax,eax
    jz p3_shell_invalid
.done:
    mov esi,.killed
    jmp term_puts
.killed db 'Process terminated with status 143.',0

term_cmd_proc_wait:
    call term_thread_id
    jc term_usage
    call sh_try_wait
    jc .legacy
    ret
.legacy:
    pushfq
    cli
    call kt_worker
    test rax,rax
    jz .no
    cmp qword [rax+tcb.process],0
    je .no
    call kthread_join
    test eax,eax
    jz .no
    popfq
    mov r12,rdx
    mov esi,.result
    call term_append
    mov rcx,r12
    call term_num
    jmp term_newline
.no: popfq
p3_shell_invalid:
    mov esi,.invalid
    jmp term_puts
.invalid db 'Not a valid process or operation in this state.',0
term_cmd_proc_wait.result db 'Process exit status: ',0

term_cmd_ipc_demo:
    call kprocess_create_pair
    test rax,rax
    jz .no
    mov r12,rax
    mov r13,rdx
    ; kthread_join is safe for workers. Desktop wait has extra IRQ wake logic;
    ; join first, report only actual status, then release both endpoints.
    mov rdi,r12
    call kthread_join
    mov r14,rdx
    mov rdi,r13
    call kthread_join
    mov r15,rdx
    mov rdi,r12
    call kthread_reap
    mov rdi,r13
    call kthread_reap
    cmp r14,71
    jne .failed
    cmp r15,72
    jne .failed
    mov esi,.yes_text
    jmp term_puts
.no: mov esi,.no_text
    jmp term_puts
.failed: mov esi,.fail_text
    jmp term_puts
.yes_text db 'IPC round trip verified: ping / pong; both processes reaped.',0
.no_text db 'Cannot launch paired processes (NX required and free memory).',0
.fail_text db 'IPC peer validation failed; both processes reaped.',0
%endif
