; Access to /data is opt-in. /bin and /apps are public program catalogs.
; No implicit MyFS3, FAT, package repository or raw device access in CPL3.
%define CAP_DATA_READ 1
%define CAP_DATA_WRITE 2
%define CAP_CLIP_READ 4
%define CAP_CLIP_WRITE 8
%define RT_FD_MAX 16
%define RT_IO_CHUNK 16384

; RDI = user pointer to a NUL-terminated string, constrained to both a
; single region and FS_PATH. All other user CPUs have stopped during use.
rt_cstring:
    mov esi,1
    xor edx,edx
    call user_span
    test eax,eax
    jz .done
    mov rcx,[r8+8]
    mov edx,[r8+16]
    add rcx,rdx
    sub rcx,rax
    cmp rcx,FS_PATH
    jbe .scan
    mov ecx,FS_PATH
.scan:
    mov rdi,rax
    mov edx,eax
    xor eax,eax
    repne scasb
    cmove eax,edx
.done:
    ret

rt_open:
    mov r13,rsi
    call rt_cstring
    test eax,eax
    jz rt_badptr
    mov esi,eax
    call mv_path
    jc rt_invalid
    mov edx,r13d
    test r13,r13
    jnz .write
    cmp eax,1
    je .allowed
    cmp eax,3
    je .allowed
    cmp eax,2
    jne rt_denied
    test dword [rbx+P_CAPS],CAP_DATA_READ
    jz rt_denied
    jmp .allowed
.write:
    cmp eax,2
    jne rt_denied
    test dword [rbx+P_CAPS],CAP_DATA_WRITE
    jz rt_denied
    mov edx,1
    cmp r13,0x241                  ; O_WRONLY | O_CREAT | O_TRUNC
    je .allowed
    inc edx
    cmp r13,0x441                  ; O_WRONLY | O_CREAT | O_APPEND
    je .allowed
    cmp dword [rbx+P_KIND],U_NATIVE
    jne rt_invalid
    cmp r13,2
    ja rt_invalid
    mov edx,r13d
.allowed:
    mov r13d,3
.find:
    cmp dword [rbx+P_FDS+r13*4],0
    je .slot
    inc r13d
    cmp r13d,RT_FD_MAX
    jb .find
    mov rax,-24
    ret
.slot:
    call vfs_open
    jc rt_file_error
    mov [rbx+P_FDS+r13*4],eax
    mov edx,eax
    dec edx
    shl edx,6
    mov eax,[rbx+P_PID]
    mov [mv_handles+rdx+D_OWNER],eax
    mov eax,r13d
    ret
rt_file_error:
    mov eax,[mv_error]
    cmp eax,mv_err_missing
    jne .busy
    mov rax,-2
    ret
.busy:
    cmp eax,mv_err_busy
    jne .full
    mov rax,-16
    ret
.full:
    cmp eax,mv_err_full
    jne .io
    mov rax,-28
    ret
.io:
    mov rax,-5
    ret

rt_fd:
    cmp rdi,3
    jb .bad
    cmp rdi,RT_FD_MAX
    jae .bad
    mov eax,[rbx+P_FDS+rdi*4]
    test eax,eax
    jz .bad
    clc
    ret
.bad: stc
    ret
rt_read:
    test rdi,rdi
    jnz .fd
    ; No implicit keyboard ownership. Non-interactive stdin is EOF.
    jmp rt_ok
.fd:
    call rt_fd
    jc rt_badfd
    mov r13d,eax
    mov rdi,rsi
    mov rsi,rdx
    cmp rsi,RT_IO_CHUNK
    jbe .len
    mov esi,RT_IO_CHUNK
.len:
    test rsi,rsi
    jz rt_ok
    mov edx,U_W
    call user_span
    test eax,eax
    jz rt_badptr
    mov edi,eax
    mov ecx,esi
    mov eax,r13d
    call vfs_read
    jc rt_file_error
    ret
rt_write_file:
    call rt_fd
    jc rt_badfd
    mov r13d,eax
    mov rdi,rsi
    mov rsi,rdx
    cmp rsi,RT_IO_CHUNK
    jbe .len
    mov esi,RT_IO_CHUNK
.len:
    test rsi,rsi
    jz rt_ok
    xor edx,edx
    call user_span
    test eax,eax
    jz rt_badptr
    mov ecx,esi
    mov esi,eax
    mov eax,r13d
    call vfs_write
    jc rt_file_error
    ret
rt_seek:
    call rt_fd
    jc rt_badfd
    cmp rdx,2
    ja rt_invalid
    test edx,edx
    jz .abs
    mov ecx,eax
    dec ecx
    shl ecx,6
    cmp edx,1
    je .cur
    add rsi,[mv_handles+rcx+D_SIZE]
    jmp .abs
.cur:
    add rsi,[mv_handles+rcx+D_POS]
.abs:
    mov rdx,rsi
    call vfs_seek
    jc rt_invalid
    ret
rt_close:
    call rt_fd
    jc rt_badfd
    mov dword [rbx+P_FDS+rdi*4],0
    call vfs_close
    jc rt_file_error
    ret

rt_close_all:
    push r13
    mov r13d,3
.loop:
    mov eax,[rbx+P_FDS+r13*4]
    test eax,eax
    jz .skip
    cmp dword [rbx+P_EXIT],0
    jne .cancel
    call vfs_close
    jmp .skip
.cancel:
    call vfs_abort
.skip:
    inc r13d
    cmp r13d,RT_FD_MAX
    jb .loop
    pop r13
    ret

; Execute a file by contents. RDI=kernel path, RSI=argv, EDX=parent,
; ECX=granted rights. Frees the input buffer after mapping private pages.
rt_launch_path:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12,rdi
    mov r13,rsi
    mov r14d,edx
    mov r15d,ecx
    mov rsi,rdi
    mov ecx,USER_LIMIT
    call vfs_load
    jc .failed
    mov rbx,rax
    mov rdi,rax
    mov rsi,rdx
    mov rdx,r12
    mov rcx,r13
    mov r8d,r14d
    mov r9d,r15d
    call rt_start
    mov rdi,rbx
    mov ebx,eax
    call kfree
    mov eax,ebx
    jmp .out
.failed:
    mov eax,[mv_error]
    mov [rt_last_error],eax
    xor eax,eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
rt_spawn:
    call rt_cstring
    test eax,eax
    jz rt_badptr
    mov esi,eax
    call mv_path
    jc rt_invalid
    cmp eax,1
    je .start
    cmp eax,3
    jne rt_denied
.start:
    mov edi,esi
    xor esi,esi
    mov edx,[rbx+P_PID]
    xor ecx,ecx                     ; no right is escalated or inherited
    call rt_launch_path
    mov [build_proc],rbx
    test eax,eax
    jnz .out
    mov rax,-8
.out:
    ret
