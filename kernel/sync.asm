; Blocking objects use caller-owned zeroed storage: queue={head,tail};
; mutex={owner TID,queue}, sem={available tokens,queue}, cv={queue}.
; One waiter link per TCB. FIFO handoff, no busy-wait for sleeping primitives.
; IRQ context may post/signal but must never take a blocking lock.
; Internal helpers: RDI=queue address, interrupts disabled.
ks_enqueue:
    mov rax,[sched_current]
    mov qword [rax+tcb.waitnext],0
    mov byte [rax+tcb.state],KT_SYNC
    mov rcx,[rdi+8]
    test rcx,rcx
    jz .first
    mov [rcx+tcb.waitnext],rax
    jmp .tail
.first:
    mov [rdi],rax
.tail:
    mov [rdi+8],rax
    ret
ks_pop:
    mov rax,[rdi]
    test rax,rax
    jz .out
    mov rcx,[rax+tcb.waitnext]
    mov [rdi],rcx
    test rcx,rcx
    jnz .wake
    mov [rdi+8],rcx
.wake:
    mov qword [rax+tcb.waitnext],0
    mov byte [rax+tcb.state],KT_READY
.out:
    ret
kmutex_lock:
    pushfq
    cli
    mov rcx,[sched_current]
    mov rax,[rcx+tcb.id]
    cmp qword [rdi],0
    je .take
    cmp [rdi],rax
    je .no
    add rdi,8
    call ks_enqueue
    int 0x81
    jmp .ok
.take:
    mov [rdi],rax
.ok:
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret
kmutex_unlock:
    pushfq
    cli
    mov rcx,[sched_current]
    mov rax,[rcx+tcb.id]
    cmp [rdi],rax
    jne .no
    add rdi,8
    call ks_pop
    test rax,rax
    jz .owner
    mov rax,[rax+tcb.id]
.owner:
    mov [rdi-8],rax
    mov eax,1
    popfq
    ret
.no:
    xor eax,eax
    popfq
    ret
ksem_wait:
    pushfq
    cli
    cmp qword [rdi],0
    jne .have
    add rdi,8
    call ks_enqueue
    int 0x81
    jmp .done
.have:
    dec qword [rdi]
.done:
    mov eax,1
    popfq
    ret
ksem_post:
    pushfq
    cli
    add rdi,8
    call ks_pop
    test rax,rax
    jnz .ok
    cmp qword [rdi-8],-1
    je .bad
    inc qword [rdi-8]
.ok:
    mov eax,1
    popfq
    ret
.bad:
    xor eax,eax
    popfq
    ret
; RDI=cv RSI=held mutex. Atomic enqueue+unlock before switch. On return
; the same mutex has been reacquired. Always recheck the caller's predicate.
kcond_wait:
    pushfq
    cli
    push rbx
    mov rbx,rsi
    mov rax,[sched_current]
    mov rcx,[rax+tcb.id]
    cmp [rbx],rcx
    jne .bad
    call ks_enqueue
    mov rdi,rbx
    call kmutex_unlock
    int 0x81
    mov rdi,rbx
    call kmutex_lock
    jmp .out
.bad:
    xor eax,eax
.out:
    pop rbx
    popfq
    ret
kcond_signal:
    pushfq
    cli
    call ks_pop
    test rax,rax
    setnz al
    movzx eax,al
    popfq
    ret
kcond_broadcast:
    pushfq
    cli
    xor edx,edx
.next:
    call ks_pop
    test rax,rax
    jz .done
    inc rdx
    jmp .next
.done:
    mov rax,rdx
    popfq
    ret
; RDI=zero-initialized, naturally aligned dword. Return original RFLAGS.
; Never block, yield or recursively acquire while held. Not an SMP claim.
kspin_lock_irqsave:
    pushfq
    pop rdx
    cli
    mov eax,1
.take:
    xchg eax,[rdi]
    test eax,eax
    jz .done
    pause
    jmp .take
.done:
    mov rax,rdx
    ret
; RDI=same lock RSI=saved RFLAGS.
kspin_unlock_irqrestore:
    mov dword [rdi],0
    push rsi
    popfq
    ret
