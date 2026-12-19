; Read only the saved frame, not the live register state of a service
; routine. All returned buffers are accessed through validated kernel aliases.
; RBX=process R12=thread RBP=frame. RAX=result or -errno. Internal services
; preserve these three registers. R13-R15 are scratch (saved by caller).
rt_syscall:
    mov rax,[rbp+F_RAX]
    mov rdi,[rbp+F_RDI]
    mov rsi,[rbp+F_RSI]
    mov rdx,[rbp+F_RDX]
%ifdef RUNTIME_COMPAT
    cmp dword [rbx+P_KIND],U_PE
    je win_service
    cmp dword [rbx+P_KIND],U_DARWIN
    je darwin_service
    cmp dword [rbx+P_KIND],U_LINUX
    jne .native
    cmp rax,257
    je linux_openat
    cmp rax,63
    je linux_uname
    cmp rax,158
    je linux_arch_prctl
    cmp rax,20
    je linux_writev
    cmp rax,5
    je linux_fstat
    cmp rax,0x400
    jae rt_nosys
.native:
%endif
    cmp rax,1
    je rt_write
    cmp rax,60
    je rt_exit_thread
    cmp rax,231
    je rt_kill
    cmp rax,24
    je rt_ok
    cmp rax,39
    je .pid
    cmp rax,110
    je .ppid
    cmp rax,186
    je .tid
    cmp rax,35
    je rt_nanosleep
    cmp rax,228
    je rt_clock
    cmp rax,9
    je rt_mmap
    cmp rax,11
    je rt_munmap
%ifdef RT_VFS
    test rax,rax
    jz rt_read
    cmp rax,2
    je rt_open
    cmp rax,3
    je rt_close
    cmp rax,8
    je rt_seek
    cmp rax,0x405
    je rt_spawn
%endif
    cmp rax,0x400
    je .new
    cmp rax,0x401
    je .join
    cmp rax,0x402
    je rt_sleep
    cmp rax,0x403
    je .ticks
    cmp rax,0x404
    je .cpus
    cmp rax,0x406
    je .wait
    cmp rax,0x407
    je rt_sync_create
    cmp rax,0x408
    je .sync
    cmp rax,0x409
    je rt_signal
    cmp rax,0x40a
    je rt_cond_wait
    cmp rax,0x40b
    jb rt_nosys
    cmp rax,0x40e
    jbe rt_control
    cmp rax,0x40f
    je .cpu
%ifdef RT_WINDOWS
    cmp rax,0x410
    je rt_window_open
    cmp rax,0x411
    je rt_window_write
%endif
    cmp rax,0x412
    je rt_send
    cmp rax,0x413
    je .receive
    cmp rax,0x414
    je .tls
    cmp rax,0x415
    je rt_event_reset
    jmp rt_nosys
.pid: mov eax,[rbx+P_PID]
    ret
.ppid: mov eax,[rbx+P_PARENT]
    ret
.tid: mov eax,[r12+T_ID]
    ret
.ticks: mov rax,[ticks]
    ret
.cpus: mov eax,[rt_online]
    ret
.cpu: mov eax,[r12+T_CPU]
    ret
.tls: mov rax,[r12+T_TLS]
    ret
.new:
    call rt_thread_new
    test eax,eax
    jz rt_again
    ret
.join:
    call rt_join_thread
    mov edx,W_JOIN
    jmp rt_may_wait
.wait:
    call rt_wait_child
    mov edx,W_WAIT
    jmp rt_may_wait
.sync:
    call rt_sync_acquire
    mov edx,W_SYNC
    jmp rt_may_wait
.receive:
    cmp dword [rbx+P_HASMSG],0
    jne .take
    mov edx,W_IPC
    jmp rt_block
.take:
    mov dword [rbx+P_HASMSG],0
    mov rax,[rbx+P_MSG]
    ret
rt_may_wait:
    cmp rax,-11
    jne rt_block.out
rt_block:
    mov dword [r12+T_STATE],BLOCKED
    mov [r12+T_WAIT],edx
    mov eax,[rbp+F_RDI]
    mov [r12+T_KEY],eax
    xor eax,eax
.out: ret
rt_ok: xor eax,eax
    ret
rt_nosys: mov rax,-38
    ret
rt_again: mov rax,-11
    ret
rt_denied: mov rax,-13
    ret
rt_badfd: mov rax,-9
    ret
rt_invalid: mov rax,-22
    ret
rt_badptr: mov rax,-14
    ret
rt_missing: mov rax,-3
    ret
rt_oom: mov rax,-12
    ret
rt_deadlock: mov rax,-35
    ret

rt_write:
    cmp rdi,1
    je .stdout
    cmp rdi,2
%ifdef RT_VFS
    jne rt_write_file
%else
    jne rt_badfd
%endif
.stdout:
    test rdx,rdx
    jz rt_ok
    cmp rdx,4096
    jbe .count
    mov edx,4096
.count:
    mov r13,rdx
    mov rdi,rsi
    mov rsi,rdx
    xor edx,edx
    call user_span
    test rax,rax
    jz rt_badptr
    mov rsi,rax
    mov rcx,r13
.emit:
    lodsb
    call term_emit
    dec ecx
    jnz .emit
    mov byte [redraw],1
    mov rax,r13
    ret

rt_sleep:
    test rdi,rdi
    jz rt_ok
    cmp rdi,0x7fffffff
    ja rt_invalid
    add rdi,[ticks]
    mov [r12+T_WAKE],rdi
    mov dword [r12+T_STATE],SLEEPING
    jmp rt_ok
rt_nanosleep:
    mov esi,16
    xor edx,edx
    call user_span
    test rax,rax
    jz rt_badptr
    mov rdi,[rax]
    cmp rdi,86400
    ja rt_invalid
    imul rdi,TIMER_HZ
    mov rax,[rax+8]
    cmp rax,1000000000
    jae rt_invalid
    add rax,1000000000/TIMER_HZ-1
    xor edx,edx
    mov ecx,1000000000/TIMER_HZ
    div rcx
    add rdi,rax
    jmp rt_sleep
rt_clock:
    cmp edi,1                       ; CLOCK_MONOTONIC
    jne rt_invalid
    mov rdi,rsi
    mov esi,16
    mov edx,U_W
    call user_span
    test rax,rax
    jz rt_badptr
    mov rdi,rax
    mov rax,[ticks]
    xor edx,edx
    mov ecx,TIMER_HZ
    div rcx
    imul rdx,1000000000/TIMER_HZ
    mov [rdi],rax
    mov [rdi+8],rdx
    jmp rt_ok

; Anonymous mappings only. First fit in a reserved user range. munmap can
; remove only complete arena allocations, never text, stacks or the veneer.
rt_mmap:
    test rdi,rdi
    jnz rt_invalid
    test rsi,rsi
    jz rt_invalid
    cmp rsi,USER_LIMIT
    ja rt_oom
    cmp rdx,3                       ; PROT_READ|PROT_WRITE
    jne rt_denied
    cmp qword [rbp+F_R10],0x22      ; MAP_PRIVATE|MAP_ANONYMOUS
    jne rt_invalid
    cmp qword [rbp+F_R9],0
    jne rt_invalid
    add rsi,4095
    and rsi,-4096
    mov edi,0x10000000
.restart:
    lea rax,[rdi+rsi]
    cmp rax,0x30000000
    ja rt_oom
    mov ecx,[rbx+P_MCOUNT]
    lea r8,[rbx+P_MAP]
.loop:
    test ecx,ecx
    jz .map
    cmp rax,[r8]
    jbe .next
    mov rdx,[r8]
    add rdx,[r8+8]
    cmp rdi,rdx
    jae .next
    mov rdi,rdx
    jmp .restart
.next:
    add r8,MAP_BYTES
    dec ecx
    jmp .loop
.map:
    mov r13,rdi
    mov edx,U_W
    call user_map
    test eax,eax
    jz rt_oom
    mov rax,r13
    ret
rt_munmap:
    cmp rdi,0x10000000
    jb rt_invalid
    cmp rdi,0x30000000
    jae rt_invalid
    test rsi,rsi
    jz rt_invalid
    cmp rsi,USER_LIMIT
    ja rt_invalid
    add rsi,4095
    and rsi,-4096
    mov edx,U_W
    call user_span
    test rax,rax
    jz rt_invalid
    cmp rsi,[r8+8]
    jne rt_invalid
    jmp user_drop

rt_join_thread:
    call rt_tid
    test eax,eax
    jz rt_missing
    cmp [rax+T_PROC],ebx
    jne rt_denied
    cmp rax,r12
    je rt_deadlock
    cmp dword [rax+T_REAP],0
    jne rt_missing
    cmp dword [rax+T_STATE],TERMINATED
    jne rt_again
    mov dword [rax+T_REAP],1
    mov eax,[rax+T_EXIT]
    ret
rt_wait_child:
    call rt_pid
    test eax,eax
    jz .dead
    mov ecx,[rbx+P_PID]
    cmp [rax+P_PARENT],ecx
    jne rt_denied
    jmp rt_again
.dead:
    call rt_history
    test eax,eax
    jz rt_missing
    mov ecx,[rbx+P_PID]
    cmp [rax+4],ecx
    jne rt_denied
    mov dword [rax+4],-1
    mov eax,[rax+8]
    ret
rt_control:
    mov r8d,eax
    call rt_tid
    test eax,eax
    jz rt_missing
    cmp [rax+T_PROC],ebx
    jne rt_denied
    cmp dword [rax+T_STATE],TERMINATED
    je rt_missing
    cmp r8d,0x40d
    je .priority
    cmp r8d,0x40e
    je .aff
    cmp r8d,0x40b
    sete byte [rax+T_PAUSE]
    jmp rt_ok
.priority:
    cmp rsi,2
    ja rt_invalid
    mov [rax+T_PRIORITY],esi
    jmp rt_ok
.aff:
    cmp esi,-1
    je .set
    cmp esi,[rt_online]
    jae rt_invalid
.set:
    mov [rax+T_AFF],esi
    jmp rt_ok
rt_send:
    call rt_pid
    test eax,eax
    jz rt_missing
    cmp rax,rbx
    je .allow
    mov ecx,[rbx+P_PID]
    cmp [rax+P_PARENT],ecx
    je .allow
    cmp [rbx+P_PARENT],edi
    jne rt_denied
.allow:
    cmp dword [rax+P_HASMSG],0
    jne rt_again
    mov [rax+P_MSG],rsi
    mov dword [rax+P_HASMSG],1
    jmp rt_ok

; Per-process handles 1..16. Record fields are kind and count/owner TID.
; The BSP serializes transitions. A condition wait both releases its mutex
; and enters the wait queue during one service operation, then reacquires.
rt_sync_create:
    cmp rdi,1
    jb rt_invalid
    cmp rdi,4
    ja rt_invalid
    cmp rsi,0x7fffffff
    ja rt_invalid
    cmp edi,2
    je .slot
    cmp edi,3
    je .event
    test esi,esi
    jnz rt_invalid
    jmp .slot
.event:
    cmp esi,1
    ja rt_invalid
.slot:
    lea r8,[rbx+P_SYNCS]
    mov eax,1
.next:
    cmp dword [r8],0
    je .set
    inc eax
    add r8,SYNC_SIZE
    cmp eax,SYNC_COUNT
    jbe .next
    jmp rt_again
.set:
    mov [r8],edi
    mov [r8+4],esi
    ret
rt_sync_handle:
    lea r8d,[rdi-1]
    cmp r8d,SYNC_COUNT
    jae .bad
    imul r8d,SYNC_SIZE
    lea r8,[rbx+P_SYNCS+r8]
    mov ecx,[r8]
    test ecx,ecx
    jz .bad
    clc
    ret
.bad:
    stc
    ret
rt_sync_acquire:
    call rt_sync_handle
    jc rt_invalid
    cmp ecx,1
    je .lock
    cmp ecx,4
    je rt_invalid
    cmp dword [r8+4],0
    je rt_again
    cmp ecx,2
    jne rt_ok
    dec dword [r8+4]
    jmp rt_ok
.lock:
    mov eax,[r12+T_ID]
    cmp [r8+4],eax
    je rt_deadlock
    cmp dword [r8+4],0
    jne rt_again
    mov [r8+4],eax
    jmp rt_ok
rt_event_reset:
    call rt_sync_handle
    jc rt_invalid
    cmp ecx,3
    jne rt_invalid
    mov dword [r8+4],0
    jmp rt_ok
rt_signal:
    call rt_sync_handle
    jc rt_invalid
    cmp ecx,4
    je .cond
    cmp ecx,1
    je .mutex
    cmp ecx,2
    je .sem
    mov dword [r8+4],1
    jmp rt_ok
.sem:
    cmp dword [r8+4],0x7fffffff
    je rt_invalid
    inc dword [r8+4]
    jmp rt_ok
.mutex:
    mov eax,[r12+T_ID]
    cmp [r8+4],eax
    jne rt_denied
    mov dword [r8+4],0
    jmp rt_ok
.cond:
    xor ecx,ecx
.scan:
    mov rax,[rt_threads+rcx*8]
    test eax,eax
    jz .next
    cmp [rax+T_PROC],ebx
    jne .next
    cmp dword [rax+T_STATE],BLOCKED
    jne .next
    cmp dword [rax+T_WAIT],W_COND
    jne .next
    cmp [rax+T_KEY],edi
    jne .next
    mov edx,[rax+T_MUTEX]
    mov [rax+T_KEY],edx
    mov dword [rax+T_WAIT],W_SYNC
    jmp rt_ok
.next:
    inc ecx
    cmp ecx,MAX_THREAD
    jb .scan
    jmp rt_ok
rt_cond_wait:
    call rt_sync_handle
    jc rt_invalid
    cmp ecx,4
    jne rt_invalid
    mov rdi,rsi
    call rt_sync_handle
    jc rt_invalid
    cmp ecx,1
    jne rt_invalid
    mov eax,[r12+T_ID]
    cmp [r8+4],eax
    jne rt_denied
    mov dword [r8+4],0
    mov [r12+T_MUTEX],esi
    mov edx,W_COND
    jmp rt_block
