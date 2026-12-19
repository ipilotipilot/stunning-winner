; Read kernel-owned counters only at the desktop service boundary.
sh_paused:
    xor ecx,ecx
    xor eax,eax
.next:
    mov rdx,[rt_threads+rcx*8]
    test edx,edx
    jz .skip
    cmp [rdx+T_PROC],ebx
    jne .skip
    cmp dword [rdx+T_STATE],TERMINATED
    je .skip
    test dword [rdx+T_PAUSE],-1
    jnz .stopped
    cmp dword [rdx+T_STATE],READY
    je .ready
    mov eax,[rdx+T_STATE]
    jmp .skip
.stopped:
    mov eax,6
.skip:
    inc ecx
    cmp ecx,MAX_THREAD
    jb .next
    ret
.ready:
    mov eax,READY
    ret

sh_pause_group:                     ; EBX process, EDI=1 stop or 0 resume
    xor ecx,ecx
.loop:
    mov rdx,[rt_threads+rcx*8]
    test edx,edx
    jz .next
    cmp [rdx+T_PROC],ebx
    jne .next
    mov [rdx+T_PAUSE],edi
.next:
    inc ecx
    cmp ecx,MAX_THREAD
    jb .loop
    ret

term_cmd_jobs:
    mov esi,.header
    call term_puts
    xor r13d,r13d
.row:
    mov rbx,[rt_processes+r13*8]
    test ebx,ebx
    jz .skip
    mov ecx,[rbx+P_PID]
    call sh_number
    mov ecx,[rbx+P_PARENT]
    call sh_number
    call sh_paused
    mov esi,[sh_states+rax*4]
    call term_append
    mov al,' '
    call term_emit
    mov ecx,[rbx+P_ACTIVE]
    call sh_number
    mov ecx,[rbx+P_PRIORITY]
    call sh_number
    mov rcx,[rbx+P_MEMORY]
    shr rcx,10
    call sh_number
    mov rcx,[rbx+P_CYCLES]
    call sh_number
    lea esi,[rbx+P_NAME]
    call term_puts
.skip:
    inc r13d
    cmp r13d,MAX_PROC
    jb .row
    ret
.header db 'PID PPID STATE TH PRI KiB CYCLES IMAGE',0
sh_states dd .none,.ready,.run,.sleep,.block,.ended,.paused
.none db '-',0
.ready db 'ready',0
.run db 'running',0
.sleep db 'sleeping',0
.block db 'blocked',0
.ended db 'terminated',0
.paused db 'paused',0
sh_number:
    call term_num
    mov al,' '
    jmp term_emit

sh_list_threads:
    mov esi,.head
    call term_puts
    xor r13d,r13d
.next:
    mov rbx,[rt_threads+r13*8]
    test ebx,ebx
    jz .skip
    mov ecx,[rbx+T_ID]
    call sh_number
    mov eax,[rbx+T_PROC]
    mov ecx,[rax+P_PID]
    call sh_number
    mov ecx,[rbx+T_CPU]
    call sh_number
    mov ecx,[rbx+T_PRIORITY]
    call sh_number
    mov ecx,[rbx+T_RUNS]
    call sh_number
    mov rcx,[rbx+T_CYCLES]
    call sh_number
    mov eax,[rbx+T_STATE]
    cmp dword [rbx+T_PAUSE],0
    je .state
    mov eax,6
.state:
    mov esi,[sh_states+rax*4]
    call term_puts
.skip:
    inc r13d
    cmp r13d,MAX_THREAD
    jb .next
    ret
.head db 'TID PID CPU PRI RUNS CYCLES STATE',0

term_cmd_fg:
    mov r12d,1
    jmp sh_resume_group
term_cmd_bg:
    xor r12d,r12d
sh_resume_group:
    call term_thread_id
    jc term_usage
    call rt_pid
    test eax,eax
    jz p3_shell_invalid
    mov ebx,eax
    test r12d,r12d
    jz .resume
    mov [sh_foreground],edi
.resume:
    xor edi,edi
    call sh_pause_group
    mov byte [rt_work],1
    ret

term_cmd_renice:
    call term_thread_id
    jc term_usage
    mov r12d,edi
    mov esi,[term_arg2]
    call sh_priority
    jc term_usage
    mov r13d,eax
    mov edi,r12d
    call rt_pid
    test eax,eax
    jz p3_shell_invalid
    mov [rax+P_PRIORITY],r13d
    ret
sh_priority:
    movzx eax,byte [rsi]
    sub eax,'0'
    cmp eax,2
    ja .bad
    cmp byte [rsi+1],0
    jne .bad
    clc
    ret
.bad:
    stc
    ret

term_cmd_nice:
    call sh_priority
    jc term_usage
    push rax
    mov r12d,2
    mov byte [sh_background],1
    mov dword [sh_caps],0
    call sh_exec
    pop r13
    cmp byte [term_failed],0
    jne .done
    mov edi,[rt_last_pid]
    call rt_pid
    test eax,eax
    jz .done
    mov [rax+P_PRIORITY],r13d
.done:
    ret

term_cmd_pgrep:
    xor r14d,r14d
    jmp sh_by_name
term_cmd_pkill:
    mov r14d,1
    jmp sh_by_name
term_cmd_killall:
    mov r14d,2
sh_by_name:
    xor r13d,r13d
.loop:
    mov rbx,[rt_processes+r13*8]
    test ebx,ebx
    jz .next
    lea esi,[rbx+P_NAME]
    mov edi,[term_arg1]
    cmp r14d,2
    jne .part
    mov edx,esi
.base:
    cmp byte [rdx],0
    je .exact
    cmp byte [rdx],'/'
    jne .inc
    lea esi,[rdx+1]
.inc:
    inc edx
    jmp .base
.exact:
    call term_equal
    jne .next
    jmp .print
.part:
    call term_contains
    jc .next
.print:
    mov ecx,[rbx+P_PID]
    call sh_number
    lea esi,[rbx+P_NAME]
    call term_puts
    test r14d,r14d
    jz .next
    mov edi,143
    call rt_kill
.next:
    inc r13d
    cmp r13d,MAX_PROC
    jb .loop
    jmp rt_collect

term_cmd_status:
    mov ecx,[sh_status]
    call term_num
    jmp term_newline
term_cmd_cpus:
    mov esi,.cpus
    call term_append
    mov ecx,[rt_online]
    call term_num
    call term_newline
    mov esi,.head
    call term_puts
    xor r12d,r12d
.row:
    imul ebx,r12d,CPU_SIZE
    add ebx,rt_cpus
    mov ecx,r12d
    call sh_number
    mov ecx,[rbx+C_ID]
    call sh_number
    mov ecx,[rbx+C_RUNS]
    call sh_number
    mov ecx,[rbx+C_TICKS]
    call sh_number
    mov rcx,[rbx+C_TOTAL]
    call sh_number
    mov ecx,[rbx+C_INVL]
    call term_num
    call term_newline
    inc r12d
    cmp r12d,[rt_online]
    jb .row
    ret
.cpus db 'Execution CPUs: ',0
.head db 'CPU APIC RUNS TIMER CYCLES CR3-SWITCHES',0
