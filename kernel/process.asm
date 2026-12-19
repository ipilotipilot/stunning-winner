; Runtime process records are private to the BSP service phase. A process
; owns one address space and one or more thread records. The only pointers
; present in a guest's initial state are guest VAs, never kernel addresses.
%define USER_VENEER 0x3ff00000
%define DEAD_COUNT 64
%define DEAD_SIZE 96
section .bss
alignb 16
rt_processes resq MAX_PROC
rt_threads resq MAX_THREAD
rt_dead resb DEAD_COUNT*DEAD_SIZE
rt_dead_next resd 1
rt_count resd 1
rt_total_exits resq 1
rt_total_faults resq 1
rt_peak resd 1
rt_last_status resd 1
rt_last_pid resd 1
rt_last_vec resd 1
rt_last_addr resq 1
rt_last_ip resq 1
rt_last_error resd 1
section .text
; Allocate PIDs, native TIDs and legacy worker IDs from the same sequence.
; IDs are never reissued within a boot. Reserve the sign bit for errno.
rt_id:
    pushfq
    cli
    mov rax,[sched_next_tid]
    cmp rax,0x7ffffffe
    jae .full
    inc qword [sched_next_tid]
    popfq
    ret
.full:
    xor eax,eax
    popfq
    ret
rt_env dq rt_env_path,rt_env_home,rt_env_os,0
    times TERM_SLOTS dq 0
rt_env_path db 'PATH=/bin:/apps',0
rt_env_home db 'HOME=/data',0
rt_env_os db 'OS=MyOS',0
rt_error_mem db 'Insufficient memory or process quota',0
rt_error_args db 'Argument list too long',0
rt_error_cpu db 'NX and SYSCALL required',0
rt_return:
    mov edi,eax
    mov eax,60
    syscall
    ud2
rt_return_end:

; Lookups return kernel-owned records. The dispatcher is the sole writer.
rt_pid:
    xor ecx,ecx
.loop:
    mov rax,[rt_processes+rcx*8]
    test eax,eax
    jz .next
    cmp edi,[rax+P_PID]
    je .end
.next:
    inc ecx
    cmp ecx,MAX_PROC
    jb .loop
    xor eax,eax
.end: ret

rt_tid:
    xor ecx,ecx
.loop:
    mov rax,[rt_threads+rcx*8]
    test eax,eax
    jz .next
    cmp edi,[rax+T_ID]
    je .end
.next:
    inc ecx
    cmp ecx,MAX_THREAD
    jb .loop
    xor eax,eax
.end: ret

rt_history:
    mov eax,rt_dead
    test edi,edi
    jz .miss
.loop:
    cmp [rax],edi
    je .out
    add eax,DEAD_SIZE
    cmp eax,rt_dead+DEAD_COUNT*DEAD_SIZE
    jb .loop
.miss:
    xor eax,eax
.out: ret

; RDI = size. All guest-visible allocations are cleared, even on slot reuse.
rt_zalloc:
    push rdi
    call kmalloc
    pop rcx
    test eax,eax
    jz .done
    mov rdi,rax
    mov rdx,rax
    xor eax,eax
    rep stosb
    mov rax,rdx
.done: ret

; RDI=image, RSI=bytes, RDX=display name, RCX=NULL or argv[] incl argv[0],
; R8D=parent or zero, R9D=rights. Return PID or zero. No publication before
; mappings, arguments, stack, TLS and the initial IRQ frame have succeeded.
rt_start:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,32
    mov r12,rdi
    mov r13,rsi
    mov r14,rdx
    mov r15,rcx
    mov [rsp],r8d
    mov [rsp+4],r9d
    mov dword [rt_last_error],rt_error_cpu
    cmp byte [rt_capable],0
    je .fail
    mov dword [rt_last_error],rt_error_mem
    xor ebp,ebp
.slot:
    cmp qword [rt_processes+rbp*8],0
    je .alloc
    inc ebp
    cmp ebp,MAX_PROC
    jb .slot
    jmp .fail
.alloc:
    mov edi,P_SIZE
    call rt_zalloc
    test eax,eax
    jz .fail
    mov ebx,eax
    call rt_id
    test eax,eax
    jz .destroy
    mov [rbx+P_PID],eax
    mov eax,[rsp]
    mov [rbx+P_PARENT],eax
    mov eax,[rsp+4]
    mov [rbx+P_CAPS],eax
    mov eax,[term_cwd]
    mov [rbx+P_CWD],eax
    mov dword [rbx+P_PRIORITY],1
    mov dword [rbx+P_MMAP],0x10000000
    mov rax,[ticks]
    mov [rbx+P_START],rax
    mov rsi,r14
    lea rdi,[rbx+P_NAME]
    mov ecx,63
.name:
    lodsb
    stosb
    test al,al
    jz .space
    loop .name
.space:
    call space_create
    jc .destroy
    mov rdi,r12
    mov rsi,r13
    call format_load
    mov ecx,[format_error]
    mov [rt_last_error],ecx
    test rax,rax
    jz .destroy
    mov [rbx+P_KIND],edx
    mov r12,rax
    mov dword [rt_last_error],rt_error_mem
    mov edi,USER_VENEER
    mov esi,4096
    mov edx,U_X
    call user_map
    test eax,eax
    jz .destroy
    mov rdi,rax
    mov esi,rt_return
    mov ecx,rt_return_end-rt_return
    rep movsb
    mov rdi,r12
    xor esi,esi
    mov edx,1
    call rt_thread_new
    test eax,eax
    jz .destroy
    mov [rbx+P_TID],eax
    mov r12,rdx
    test r15,r15
    jnz .args
    mov [rsp+8],r14
    mov qword [rsp+16],0
    lea r15,[rsp+8]
.args:
    cmp dword [rbx+P_KIND],U_PE
    je .publish
    mov rdi,r12
    mov rsi,r15
    call rt_args
    jnc .publish
    mov dword [rt_last_error],rt_error_args
    mov rdi,r12
    call rt_thread_free
    jmp .destroy
.publish:
    mov dword [rbx+P_STATE],READY
    mov [rt_processes+rbp*8],rbx
    inc dword [rt_count]
    mov byte [rt_work],1
    mov eax,[rbx+P_PID]
    mov [rt_last_pid],eax
    mov dword [rt_last_error],0
    jmp .out
.destroy:
    call space_destroy
    mov rdi,rbx
    call kfree
.fail:
    xor eax,eax
.out:
    add rsp,32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; Initial SysV stack. Copy strings into a bounded top area, build argv and
; envp below them, include AT_PAGESZ, AT_ENTRY and AT_NULL. Both arrays
; are private even when the child shares a program image with its parent.
rt_args:
    push r12
    push r13
    mov r12,rdi
    mov r13,[r12+T_STACK]
    add r13,USTACK_BYTES-8192
    lea rdx,[r13+8]
    lea rdi,[r13+512]
    mov r8,[r12+T_TLS]
    sub r8,8192
    mov rax,[r12+T_FRAME]
    mov [rax+F_RSP],r8
    mov qword [rax+F_RDI],0
    mov qword [r13],0
    xor r9d,r9d
    xor r10d,r10d
.ptr:
    mov rax,[rsi]
    add rsi,8
    test rax,rax
    jz .endlist
    inc r10d
    cmp r10d,48
    ja .fail
    mov rcx,rdi
    sub rcx,r13
    add rcx,r8
    mov [rdx],rcx
    add rdx,8
.str:
    lea rcx,[r13+8192]
    cmp rdi,rcx
    jae .fail
    mov cl,[rax]
    inc rax
    mov [rdi],cl
    inc rdi
    test cl,cl
    jnz .str
    jmp .ptr
.endlist:
    mov qword [rdx],0
    add rdx,8
    test r9d,r9d
    jnz .aux
    mov [r13],r10
    inc r9d
    mov esi,rt_env
    jmp .ptr
.aux:
    mov qword [rdx],6
    mov qword [rdx+8],4096
    mov qword [rdx+16],9
    mov rax,[r12+T_FRAME]
    mov rax,[rax+F_RIP]
    mov [rdx+24],rax
    mov qword [rdx+32],0
    mov qword [rdx+40],0
    clc
    jmp .out
.fail:
    stc
.out:
    pop r13
    pop r12
    ret

; RBX=process, RDI=guest entry, RSI=arg, EDX=priority. RAX=TID, RDX=record.
; Each global thread slot has a disjoint guarded range within its own CR3.
rt_thread_new:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12,rdi
    mov r13,rsi
    mov r14d,edx
    cmp edx,2
    ja .bad
    cmp dword [rbx+P_THREADS],U_THREAD_LIMIT
    jae .bad
    mov esi,1
    mov edx,U_X
    call user_span
    test rax,rax
    jz .bad
    xor ebp,ebp
.slot:
    cmp qword [rt_threads+rbp*8],0
    je .alloc
    inc ebp
    cmp ebp,MAX_THREAD
    jb .slot
    jmp .bad
.alloc:
    mov edi,T_SIZE
    call rt_zalloc
    test eax,eax
    jz .bad
    mov r15,rax
    call rt_id
    test eax,eax
    jz .free
    mov [r15+T_ID],eax
    mov [r15+T_IDX],ebp
    mov [r15+T_PROC],ebx
    mov [r15+T_PRIORITY],r14d
    mov dword [r15+T_AFF],-1
    mov edi,KSTACK_BYTES
    call rt_zalloc
    test eax,eax
    jz .free
    mov [r15+T_KSTACK],rax
    lea rax,[rax+KSTACK_BYTES-FRAME_BYTES]
    mov [r15+T_FRAME],rax
    imul eax,ebp,USER_STACK_STEP
    mov edi,USER_FIRST_STACK
    sub edi,eax
    mov [r15+T_USERBASE],rdi
    mov esi,USER_BLOCK
    mov edx,U_W
    mov [build_proc],rbx
    call user_map
    test eax,eax
    jz .stackfree
    mov [r15+T_STACK],rax
    mov rdx,[r15+T_USERBASE]
    add rdx,USTACK_BYTES
    mov [r15+T_TLS],rdx
    mov [rax+USTACK_BYTES],rdx
    mov ecx,[r15+T_ID]
    mov [rax+USTACK_BYTES+8],ecx
    mov qword [rax+USTACK_BYTES-40],USER_VENEER
    sub rdx,40
    mov rsi,[r15+T_FRAME]
    mov [rsi+F_RIP],r12
    mov [rsi+F_RDI],r13
    mov qword [rsi+F_CS],0x2b
    mov qword [rsi+F_FLAGS],0x202
    mov [rsi+F_RSP],rdx
    mov qword [rsi+F_SS],0x23
    lea rdi,[r15+T_FX]
    mov esi,kt_fx_clean
    mov ecx,64
    rep movsq
    mov dword [r15+T_STATE],READY
    mov [rt_threads+rbp*8],r15
    inc dword [rbx+P_THREADS]
    inc dword [rbx+P_ACTIVE]
    mov eax,[r15+T_ID]
    mov rdx,r15
    jmp .out
.stackfree:
    mov rdi,[r15+T_KSTACK]
    call kfree
.free:
    mov rdi,r15
    call kfree
.bad:
    xor eax,eax
    xor edx,edx
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

; Only after the last CPU has left this thread's CR3. No queued pointers
; survive the service phase. Unjoined threads retain exit codes until join.
rt_thread_free:
    push rbx
    push r12
    mov r12,rdi
    mov ebx,[r12+T_PROC]
    mov eax,[r12+T_IDX]
    mov qword [rt_threads+rax*8],0
    dec dword [rbx+P_THREADS]
    mov rdi,[r12+T_USERBASE]
    call user_drop
    mov rdi,[r12+T_KSTACK]
    call kfree
    mov rdi,r12
    call kfree
    pop r12
    pop rbx
    ret

; RBX=process, EDI=status. Mark first, reclaim only after handling every
; completed CPU. This prevents a second completion using a freed sibling.
rt_kill:
    cmp dword [rbx+P_STATE],TERMINATED
    je .done
    mov [rbx+P_EXIT],edi
    mov dword [rbx+P_STATE],TERMINATED
.done:
    ret

; R12=current thread, RBX=process.
rt_exit_thread:
    mov [r12+T_EXIT],edi
    mov dword [r12+T_STATE],TERMINATED
    mov eax,[r12+T_DETACHED]
    mov [r12+T_REAP],eax
    mov eax,[r12+T_ID]
    cmp eax,[rbx+P_TID]
    jne .other
    mov [rbx+P_EXIT],edi
.other:
    lea rdx,[rbx+P_SYNCS]
    mov ecx,SYNC_COUNT
.unlock:
    cmp dword [rdx],1
    jne .skip
    cmp eax,[rdx+4]
    jne .skip
    mov dword [rdx+4],0
.skip:
    add rdx,SYNC_SIZE
    loop .unlock
    dec dword [rbx+P_ACTIVE]
    jnz .out
    mov edi,[rbx+P_EXIT]
    jmp rt_kill
.out:
    ret

rt_collect:
    push rbx
    push r12
    push r13
    xor r12d,r12d
.th:
    mov rdi,[rt_threads+r12*8]
    test edi,edi
    jz .next
    mov ebx,[rdi+T_PROC]
    cmp dword [rbx+P_STATE],TERMINATED
    je .drop
    cmp dword [rdi+T_REAP],0
    je .next
.drop:
    call rt_thread_free
.next:
    inc r12d
    cmp r12d,MAX_THREAD
    jb .th
    xor r12d,r12d
.proc:
    mov rbx,[rt_processes+r12*8]
    test ebx,ebx
    jz .more
    cmp dword [rbx+P_STATE],TERMINATED
    jne .more
    imul edi,[rt_dead_next],DEAD_SIZE
    add edi,rt_dead
    inc dword [rt_dead_next]
    and dword [rt_dead_next],DEAD_COUNT-1
    mov rax,[rbx+P_PID]
    stosq
    mov eax,[rbx+P_EXIT]
    mov [rt_last_status],eax
    stosq
    mov rax,[rbx+P_TICKS]
    stosq
    mov rax,[rbx+P_CYCLES]
    stosq
    lea rsi,[rbx+P_NAME]
    mov ecx,8
    rep movsq
    inc qword [rt_total_exits]
    mov qword [rt_processes+r12*8],0
    dec dword [rt_count]
%ifdef RT_VFS
    call rt_close_all
%endif
    call space_destroy
    mov rdi,rbx
    call kfree
.more:
    inc r12d
    cmp r12d,MAX_PROC
    jb .proc
    pop r13
    pop r12
    pop rbx
    ret
