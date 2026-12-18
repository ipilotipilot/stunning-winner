; Split 1..N*STEPS across pinned threads. No calls in the arithmetic loop.
; The three independent totals check register, spinlock and atomic handling.
%include "sdk/myos.inc"
%ifndef STEPS
%define STEPS 5000000
%endif
image_start _start
_start:
    mov eax,SYS_online_cpus
    syscall
    mov [n],eax
    mov edi,SYNC_EVENT
    xor esi,esi
    mov eax,SYS_sync_create
    syscall
    mov [gate],eax
    xor r12d,r12d
.new:
    lea rdi,[worker]
    mov esi,r12d
    mov edx,r12d
    and edx,1
    mov eax,SYS_thread_create
    syscall
    test eax,eax
    jle failure
    mov [ids+4*r12],eax
    inc r12d
    cmp r12d,[n]
    jb .new
    mov edi,[gate]
    mov eax,SYS_signal
    syscall
    xor r12d,r12d
.join:
    mov edi,[ids+4*r12]
    mov eax,SYS_join
    syscall
    cmp eax,42
    jne failure
    inc r12d
    cmp r12d,[n]
    jb .join
    mov rdi,[atomic_sum]
    cmp rdi,[locked_sum]
    jne failure
    call my_print_u64
    mov edi,[cpus]
    call my_print_u64
    terminate 0
failure:
    mov edi,99
    mov eax,SYS_exit_group
    syscall
    ud2

worker:
    mov r12,rdi
    mov eax,SYS_gettid
    syscall
    cmp eax,[fs:8]
    jne failure
    mov edi,eax
    mov esi,r12d
    mov eax,SYS_affinity
    syscall
    test eax,eax
    jnz failure
    mov edi,[gate]
    mov eax,SYS_sync_wait
    syscall
    test eax,eax
    jnz failure
    mov eax,SYS_cpu_index
    syscall
    cmp eax,r12d
    jne failure
    mov eax,1
    cpuid
    shr ebx,24
    lock bts [cpus],ebx
    mov r15,0x1234567887654321
    add r15,r12
    mov [fs:16],r15
    movq xmm15,r15
    mov [fs:24],r12d
    fild dword [fs:24]
    mov eax,SYS_yield
    syscall
    imul r13,r12,STEPS
    mov ecx,STEPS
    xor r14d,r14d
.sum:
    inc r13
    add r14,r13
    dec ecx
    jnz .sum
    movq rax,xmm15
    cmp rax,[fs:16]
    jne failure
    cmp rax,r15
    jne failure
    fistp dword [fs:32]
    cmp [fs:32],r12d
    jne failure
    lock add [atomic_sum],r14
    lea rdi,[spin]
    call my_spin_lock
    add [locked_sum],r14
    call my_spin_unlock
    mov eax,42
    ret
%include "sdk/lib.inc"
section .data
align 8
atomic_sum dq 0
locked_sum dq 0
spin dd 0
n dd 0
gate dd 0
cpus dd 0
ids times 16 dd 0
image_end
