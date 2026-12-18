%define P2N 24
section .bss
alignb 8
p2_ids resq P2N
p2_rows resq 4*(P2N+3)
p2_mutex resq 3
p2_gate resq 3
p2_ready resq 3
p2_cv resq 2
p2_spin resq 1
p2_flag resq 1
p2_count resq 1
p2_free resq 1
p2_heap resq 1
p2_maps resq 1
section .text
p2_msg db 'P2: 24 concurrent workers, guard stacks, two full create/reap cycles, FIFO sync and memory counters passed',0
p2_failmsg db 'Preview 2 scheduler probe failed',0
p2_fail:
    mov esi,p2_failmsg
    jmp panic

p2_probe:
    xor r15d,r15d
.cycle:
    mov qword [p2_flag],0
    mov qword [p2_count],0
    mov rax,[pmm_free]
    mov [p2_free],rax
    mov rax,[heap_used]
    mov [p2_heap],rax
    mov rax,[vmm_count]
    mov [p2_maps],rax
    xor ebx,ebx
.create:
    mov edi,p2_worker
    mov esi,ebx
    xor edx,edx
    call kthread_create
    test rax,rax
    jz p2_fail
    mov [p2_ids+rbx*8],rax
    inc ebx
    cmp ebx,P2N
    jb .create
    mov edi,p2_rows
    mov esi,P2N+3
    call kthread_snapshot
    cmp rax,P2N+3
    jne p2_fail
    mov edi,p2_rows
    mov esi,2
    call kthread_snapshot
    cmp eax,2
    jne p2_fail
    mov ebx,P2N
.post:
    mov edi,p2_gate
    call ksem_post
    dec ebx
    jnz .post
    mov ebx,P2N
.await:
    mov edi,p2_ready
    call ksem_wait
    dec ebx
    jnz .await
    mov edi,p2_mutex
    call kmutex_lock
    cmp eax,1
    jne p2_fail
    mov edi,p2_mutex
    call kmutex_lock
    test eax,eax
    jnz p2_fail
    mov qword [p2_flag],1
    mov edi,p2_cv
    call kcond_signal
    cmp eax,1
    jne p2_fail
    mov edi,p2_cv
    call kcond_broadcast
    cmp eax,P2N-1
    jne p2_fail
    mov edi,p2_mutex
    call kmutex_unlock
    xor ebx,ebx
.join:
    mov rdi,[p2_ids+rbx*8]
    call kthread_join
    cmp eax,1
    jne p2_fail
    lea rax,[rbx+100]
    cmp rax,rdx
    jne p2_fail
    mov rdi,[p2_ids+rbx*8]
    call kthread_reap
    cmp eax,1
    jne p2_fail
    mov rdi,[p2_ids+rbx*8]
    call kthread_reap
    test eax,eax
    jnz p2_fail
    inc ebx
    cmp ebx,P2N
    jb .join
    cmp qword [p2_count],P2N
    jne p2_fail
    cmp qword [sched_count],3
    jne p2_fail
    mov rax,[heap_used]
    cmp rax,[p2_heap]
    jne p2_fail
    mov rax,[vmm_count]
    cmp rax,[p2_maps]
    jne p2_fail
    test r15d,r15d
    jz .next
    ; A first mapping can legitimately cache intermediate page tables.
    mov rax,[pmm_free]
    cmp rax,[p2_free]
    jne p2_fail
.next:
    inc r15d
    cmp r15d,2
    jb .cycle
    LOG p2_msg
    xor eax,eax
    ret

p2_worker:
    mov r12,rdi
    mov edi,p2_gate
    call ksem_wait
    mov edi,p2_mutex
    call kmutex_lock
    cmp eax,1
    jne p2_fail
    mov edi,p2_ready
    call ksem_post
.cv:
    cmp qword [p2_flag],0
    jne .go
    mov edi,p2_cv
    mov esi,p2_mutex
    call kcond_wait
    cmp eax,1
    jne p2_fail
    jmp .cv
.go:
    ; Deliberately yield while holding a sleeping mutex to force contention.
    mov r13,[p2_count]
    call kthread_yield
    cmp r13,[p2_count]
    jne p2_fail
    inc qword [p2_count]
    mov edi,p2_mutex
    call kmutex_unlock
    cmp eax,1
    jne p2_fail
    mov edi,p2_mutex
    call kmutex_unlock
    test eax,eax
    jnz p2_fail
    mov edi,p2_spin
    call kspin_lock_irqsave
    mov rsi,rax
    pushfq
    pop rdx
    test edx,0x200
    jnz p2_fail
    mov edi,p2_spin
    call kspin_unlock_irqrestore
    pushfq
    pop rdx
    test edx,0x200
    jz p2_fail
    lea rdi,[r12+500]
    call kmalloc
    test rax,rax
    jz p2_fail
    mov r14,rax
    mov [r14],r12
    call kthread_yield
    cmp [r14],r12
    jne p2_fail
    mov rdi,r14
    call kfree
    cmp eax,1
    jne p2_fail
    lea rax,[r12+100]
    ret
