; Shell launch and PATH lookup. The environment value is read from existing
; Terminal variables. Append a slash only at a component boundary.
sh_default_path db '/bin:/apps',0
sh_path_name db 'PATH',0
sh_data_option db '--data',0
sh_exec_name db 'Started PID ',0
sh_exec_exit db 'Process exit status: ',0
sh_foreground dd 0
sh_status dd 0
sh_caps dd 0
sh_background db 0
section .bss
alignb 8
sh_argv resq TERM_ARGS+2
sh_exec_path resb FS_PATH
sh_env_text resb TERM_SLOTS*TERM_SLOT_SIZE
section .text

sh_find_path:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12,rsi
    call term_strlen
    cmp ecx,FS_PATH
    jae .bad
    mov r13d,ecx
    mov rdi,rsi
    mov al,'/'
    repne scasb
    je .explicit
    mov esi,sh_path_name
    call term_env_find
    mov r14d,sh_default_path
    jc .dir
    mov r14d,[rbx]
.dir:
    mov edi,sh_exec_path
.copy:
    mov al,[r14]
    test al,al
    jz .join
    cmp al,':'
    je .join
    inc r14
    stosb
    cmp edi,sh_exec_path+FS_PATH-2
    jae .bad
    jmp .copy
.join:
    cmp edi,sh_exec_path
    je .advance
    cmp byte [rdi-1],'/'
    je .append
    mov al,'/'
    stosb
.append:
    lea rax,[rdi+r13]
    cmp rax,sh_exec_path+FS_PATH
    jae .advance
    lea ecx,[r13+1]
    mov rsi,r12
    rep movsb
    mov esi,sh_exec_path
    xor edx,edx
    call vfs_open
    jc .advance
    call vfs_close
    mov esi,sh_exec_path
    clc
    jmp .out
.advance:
    cmp byte [r14],0
    je .bad
    inc r14
    jmp .dir
.explicit:
    mov rsi,r12
    xor edx,edx
    call vfs_open
    jc .bad
    call vfs_close
    mov rsi,r12
    clc
    jmp .out
.bad:
    mov rsi,r12
    stc
.out:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

sh_which:
    mov esi,[term_arg1]
    call sh_find_path
    jc term_no_command
    jmp term_puts

sh_external:
    xor r12d,r12d
    mov byte [sh_background],0
    mov dword [sh_caps],0
    jmp sh_exec
term_cmd_run:
    mov byte [sh_background],0
    jmp sh_launch
term_cmd_start:
    mov byte [sh_background],1
sh_launch:
    mov r12d,1
    mov dword [sh_caps],0
    mov edi,sh_data_option
    call term_equal
    jne sh_exec
    cmp dword [term_argc],2
    jb term_usage
    mov dword [sh_caps],CAP_DATA_READ|CAP_DATA_WRITE
    inc r12d
sh_exec:
    cmp byte [term_piped],0
    jne term_execute.stream_error
    cmp byte [term_sink],0
    jne term_execute.stream_error
    mov r13d,[term_argc]
    mov eax,[term_argv+r13*4]
    cmp word [rax],'&'
    jne .path
    cmp r13d,r12d
    jbe term_usage
    mov byte [sh_background],1
    dec r13d
.path:
    mov esi,[term_argv+r12*4]
    call sh_find_path
    jnc .args
    mov dword [sh_status],127
    test r12d,r12d
    jz term_no_command
    jmp sh_volume_missing
.args:
    mov r14,rsi
    mov edi,sh_argv
.copy:
    mov eax,[term_argv+r12*4]
    stosq
    inc r12d
    cmp r12d,r13d
    jbe .copy
    xor eax,eax
    stosq
    call sh_environment
    mov rdi,r14
    mov esi,sh_argv
    xor edx,edx
    mov ecx,[sh_caps]
    call rt_launch_path
    test eax,eax
    jz .failed
    cmp byte [sh_background],0
    jne .msg
    mov [sh_foreground],eax
.msg:
    mov ecx,eax
    mov esi,sh_exec_name
    call term_append
    call term_num
    jmp term_newline
.failed:
    mov dword [sh_status],126
    mov esi,[rt_last_error]
    jmp term_error

; Build NUL-terminated KEY=VALUE strings, then rt_args copies them to each
; guest. Do not expose shell buffer addresses in the process stack.
sh_environment:
    pusha
    mov ebx,term_env
    mov edi,sh_env_text
    mov r12d,rt_env
    xor r13d,r13d
.slot:
    cmp dword [rbx],0
    je .next
    lea esi,[rbx+4]
    push rdi
    mov edi,sh_path_name
    call term_equal
    pop rdi
    jne .used
    mov r13d,1
.used:
    mov [r12],rdi
    add r12d,8
.key:
    lodsb
    test al,al
    jz .eq
    stosb
    jmp .key
.eq:
    mov al,'='
    stosb
    mov esi,[rbx]
.value:
    lodsb
    stosb
    test al,al
    jnz .value
.next:
    add ebx,TERM_SLOT_SIZE
    cmp ebx,term_env+TERM_SLOTS*TERM_SLOT_SIZE
    jb .slot
    test r13d,r13d
    jnz .defaults
    mov qword [r12],rt_env_path
    add r12d,8
.defaults:
    mov qword [r12],rt_env_home
    mov qword [r12+8],rt_env_os
    mov qword [r12+16],0
    popa
    ret

; The desktop continues processing events while the foreground job runs.
sh_foreground_poll:
    cmp dword [sh_foreground],0
    je .ret
    pusha
    mov edi,[sh_foreground]
    call rt_history
    test eax,eax
    jz .done
    mov dword [sh_foreground],0
    mov ecx,[rax+8]
    mov [sh_status],ecx
    cmp dword [term_row_size],0
    je .print
    call term_newline
.print:
    mov esi,sh_exec_exit
    call term_append
    call term_num
    call term_newline
    mov byte [redraw],1
.done:
    popa
.ret:
    ret

sh_foreground_key:
    cmp al,3
    je .stop
    cmp al,27
    je .detach
    cmp al,26
    jne .done
    mov edi,[sh_foreground]
    call rt_pid
    test eax,eax
    jz .detach
    mov ebx,eax
    mov edi,1
    call sh_pause_group
.detach:
    mov dword [sh_foreground],0
.done:
    ret
.stop:
    mov edi,[sh_foreground]
    call rt_pid
    test eax,eax
    jz .detach
    mov ebx,eax
    mov edi,130
    call rt_kill
    jmp rt_collect

sh_try_wait:
    push rdi
    call rt_pid
    pop rdi
    test eax,eax
    jz .history
    mov [sh_foreground],edi
    clc
    ret
.history:
    call rt_history
    test eax,eax
    jz .old
    mov [sh_foreground],edi
    call sh_foreground_poll
    clc
    ret
.old:
    stc
    ret

sh_try_kill:
    call rt_pid
    test eax,eax
    jz .old
    mov ebx,eax
    mov edi,143
    call rt_kill
    call rt_collect
    mov eax,1
    clc
    ret
.old:
    stc
    ret
