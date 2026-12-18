%include "sdk/myos.inc"
%macro action 2
    mov edi,%2
    mov eax,%1
    syscall
    test eax,eax
    jnz fail
%endmacro
image_start _start
_start:
    ; Allocate mutex, semaphore, event and condition variable.
    mov r12d,1
.alloc:
    mov edi,r12d
    xor esi,esi
    mov eax,SYS_sync_create
    syscall
    cmp eax,r12d
    jne fail
    inc r12d
    cmp r12d,5
    jb .alloc
    action SYS_sync_wait,1
    lea rdi,[child]
    mov esi,1234
    mov edx,1
    mov eax,SYS_thread_create
    syscall
    test eax,eax
    jle fail
    mov r14d,eax
    action SYS_suspend,r14d
    action SYS_signal,2
    mov esi,2
    action SYS_set_priority,r14d
    action SYS_sleep,2
    cmp dword [seen],0
    jne fail
    action SYS_resume,r14d
    mov esi,1
    action SYS_condition_wait,4
    cmp dword [seen],1234
    jne fail
    ; A second acquire by the owner must return EDEADLK.
    mov edi,1
    mov eax,SYS_sync_wait
    syscall
    cmp rax,-35
    jne fail
    action SYS_signal,1
    action SYS_signal,3
    mov edi,r14d
    mov eax,SYS_join
    syscall
    cmp eax,77
    jne fail
    action SYS_event_reset,3
    mov edi,r14d
    mov eax,SYS_join
    syscall
    cmp rax,-3
    jne fail
    mov edi,1
    mov esi,0x100000
    mov edx,8
    mov eax,SYS_write
    syscall
    cmp rax,-14
    jne fail
    mov edi,1
    mov rsi,0xffffffffffffffff
    mov edx,2
    mov eax,SYS_write
    syscall
    cmp rax,-14
    jne fail
    mov eax,SYS_mmap
    xor edi,edi
    mov esi,8192
    mov edx,3
    mov r10d,0x22
    mov r8,-1
    xor r9d,r9d
    syscall
    test rax,rax
    jle fail
    cmp qword [rax+8184],0
    jne fail
    mov qword [rax+8184],456
    mov rdi,rax
    mov eax,SYS_munmap
    syscall
    test rax,rax
    jnz fail
    write_stdout ok,ok_end-ok
    terminate 0
child:
    mov r13,rdi
    action SYS_sync_wait,2
    mov [seen],r13d
    action SYS_sync_wait,1
    action SYS_signal,4
    action SYS_signal,1
    action SYS_sync_wait,3
    mov eax,77
    ret
fail:
    mov edi,99
    mov eax,SYS_exit_group
    syscall
    ud2
section .data
seen dd 0
ok db 'thread and memory checks passed',10
ok_end:
image_end
