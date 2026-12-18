; Compiled only with -DKERNEL_V05_TEST=1. Real native workers (no yields in
; the arithmetic loop); the harness reads evidence recorded by IRQ dispatch.
section .bss
alignb 8
kv_probe:
kv_tid resq 2
kv_iter resq 2
kv_fpu resd 2
kv_stack resq 2
kv_result resq 2
kv_trace_n resq 1
kv_events resq 256*5          ; tick, vector, outgoing TID, incoming TID, frame
section .text
kv_probe_label db 'sched-probe=',0
kv_pass db 'Native thread checks passed',0
kv_failed db 'Native thread checks failed',0
kv_magic dq 0x103040506070809,0x296800518420706
kv_float dd 12345,54321

kernel_v05_begin:
    mov eax,kv_probe
    mov esi,kv_probe_label
    call log_hex
    xor esi,esi
    mov edi,kv_compute
    xor edx,edx
    call kthread_create
    mov [kv_tid],rax
    mov edi,kv_compute
    mov esi,1
    mov edx,1
    call kthread_create
    mov [kv_tid+8],rax
    mov edi,kv_validate
    xor esi,esi
    xor edx,edx
    call kthread_create
    ret

kernel_v05_trace:
    mov r8,[kv_trace_n]
    cmp r8,256
    jae .done
    lea r8,[r8+r8*4]
    lea r8,[kv_events+r8*8]
    mov r9,[ticks]
    mov [r8],r9
    mov [r8+8],rsi
    mov r9,[kt_id+rcx*8]
    mov [r8+16],r9
    mov r9,[kt_id+rdx*8]
    mov [r8+24],r9
    mov [r8+32],rdi
    inc qword [kv_trace_n]
.done:
    ret

kv_compute:
    mov r13,rdi                 ; worker id 0 or 1
    mov [kv_stack+r13*8],rsp
    mov r12,[kv_magic+r13*8]
    movq xmm15,r12
    fild dword [kv_float+r13*4]
    call kthread_tls
    mov [rax],r12
    mov r14,rax
    mov ebx,[sched_current]
    xor r15d,r15d
.spin:
    inc r15
    cmp r12,[kv_magic+r13*8]
    jne kv_fail
    movq rax,xmm15
    cmp rax,r12
    jne kv_fail
    cmp r12,[r14]
    jne kv_fail
    fist dword [kv_fpu+r13*4]
    mov edx,[kv_fpu+r13*4]
    cmp edx,[kv_float+r13*4]
    jne kv_fail
    mov [kv_iter+r13*8],r15
    cmp qword [kt_time+rbx*8],15 ; not wall time: ticks charged to this worker
    jb .spin
    fstp st0
    mov rax,r12
    ret

kv_fail:
    mov esi,kv_failed
    jmp panic

kv_validate:
    ; Prove a blocked join, a completed/dead join, stale IDs after reap,
    ; reuse of finite slots, sleep and handle distinctness.
    mov rdi,[kv_tid]
    call kthread_join
    test eax,eax
    jz kv_fail
    mov [kv_result],rdx
    cmp rdx,[kv_magic]
    jne kv_fail
    mov rdi,[kv_tid+8]
    call kthread_join
    test eax,eax
    jz kv_fail
    mov [kv_result+8],rdx
    cmp rdx,[kv_magic+8]
    jne kv_fail
    mov rdi,[kv_tid]
    call kthread_reap
    cmp eax,1
    jne kv_fail
    mov rdi,[kv_tid]
    call kthread_join
    test eax,eax
    jnz kv_fail
    pushfq
    cli
    mov edi,kv_sleep
    mov esi,21
    mov edx,2
    call kthread_create
    cmp rax,[kv_tid+8]
    jbe kv_fail
    mov r15,rax
    mov rdi,r15
    call kthread_suspend
    cmp eax,1
    jne kv_fail
    popfq
    mov edi,2
    call kthread_sleep
    mov rdi,r15
    call kt_lookup
    cmp byte [kt_state+rax],KT_PAUSED
    jne kv_fail
    cmp qword [kt_time+rax*8],0
    jne kv_fail
    mov rdi,r15
    call kthread_resume
    cmp eax,1
    jne kv_fail
    mov rdi,r15
    call kthread_join
    cmp eax,1
    jne kv_fail
    cmp rdx,42
    jne kv_fail
    mov rdi,r15
    call kthread_reap
    cmp eax,1
    jne kv_fail
    mov rdi,[kv_tid+8]
    call kthread_reap
    cmp eax,1
    jne kv_fail
    pushfq
    cli
    LOG kv_pass
    popfq
    xor eax,eax
    ret
kv_sleep:
    mov r12,rdi
    mov r13,[ticks]
    mov edi,3
    call kthread_sleep
    mov rax,[ticks]
    sub rax,r13
    cmp rax,3
    jb kv_fail
    lea rax,[r12+r12]
    ret
