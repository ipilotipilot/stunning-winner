; Static Linux x86-64 ABI extensions. Common calls use kernel/services.asm.
linux_openat:
    cmp edi,-100                    ; AT_FDCWD, absolute sandbox paths only
    jne rt_badfd
    mov rdi,rsi
    mov rsi,rdx
    jmp rt_open
linux_arch_prctl:
    cmp edi,0x1002
    je .set
    cmp edi,0x1003
    jne rt_invalid
    mov rdi,rsi
    mov esi,8
    mov edx,U_W
    call user_span
    test eax,eax
    jz rt_badptr
    mov rdx,[r12+T_TLS]
    mov [rax],rdx
    jmp rt_ok
.set:
    mov rdi,rsi
    mov esi,1
    mov edx,U_W
    call user_span
    test eax,eax
    jz rt_badptr
    mov [r12+T_TLS],rdi
    jmp rt_ok

linux_uname:
    mov esi,6*65
    mov edx,U_W
    call user_span
    test eax,eax
    jz rt_badptr
    mov edi,eax
    mov esi,.data
    mov ecx,6*65
    rep movsb
    jmp rt_ok
.data:
%macro UTS 1
%%a db %1,0
    times 65-($-%%a) db 0
%endmacro
    UTS 'MyOS'
    UTS 'myos'
    UTS '0.5'
    UTS 'Linux ABI subset'
    UTS 'x86_64'
    UTS '(none)'
%unmacro UTS 1
linux_fstat:
    call rt_fd
    jc rt_badfd
    mov rdi,rsi
    mov esi,144
    mov edx,U_W
    mov r13d,eax
    call user_span
    test eax,eax
    jz rt_badptr
    mov r14,rax
    mov eax,r13d
    call vfs_size
    jc rt_badfd
    mov rsi,rax
    mov rdi,r14
    xor eax,eax
    mov ecx,18
    rep stosq
    mov qword [r14+16],1
    mov dword [r14+24],0o100600
    mov [r14+48],rsi
    mov qword [r14+56],512
    add rsi,511
    shr rsi,9
    mov [r14+64],rsi
    jmp rt_ok
linux_writev:
    cmp rdx,16
    ja rt_invalid
    test rdx,rdx
    jz rt_ok
    mov r15,rdx
    mov rdi,rsi
    shl rdx,4
    mov rsi,rdx
    xor edx,edx
    call user_span
    test eax,eax
    jz rt_badptr
    mov r14,rax
    xor r13d,r13d
.next:
    mov rdi,[rbp+F_RDI]
    mov rsi,[r14]
    mov rdx,[r14+8]
    push r13
    push r14
    push r15
    call rt_write
    pop r15
    pop r14
    pop r13
    test rax,rax
    js .error
    add r13,rax
    cmp rax,[r14+8]
    jne .done
    add r14,16
    dec r15
    jnz .next
.done:
    mov rax,r13
    ret
.error:
    test r13,r13
    jnz .done
    ret

; Darwin class UNIX. Carry indicates positive errno, unlike Linux.
darwin_service:
    sub rax,0x2000000
    cmp rax,1
    je rt_kill
    cmp rax,20
    je .pid
    cmp rax,39
    je .ppid
    cmp rax,3
    je .read
    cmp rax,4
    je .write
    cmp rax,5
    je .open
    cmp rax,6
    je .close
    cmp rax,199
    je .seek
    mov eax,78
    jmp .err
.pid:
    mov eax,[rbx+P_PID]
    jmp .ok
.ppid:
    mov eax,[rbx+P_PARENT]
    jmp .ok
.read:
    call rt_read
    jmp .result
.write:
    call rt_write
    jmp .result
.open:
    test esi,esi
    jz .path
    cmp esi,0x601                  ; WRONLY|CREAT|TRUNC
    jne .bad
    mov esi,0x241
.path:
    call rt_open
    jmp .result
.close:
    call rt_close
    jmp .result
.seek:
    call rt_seek
.result:
    test rax,rax
    jns .ok
    neg rax
    cmp eax,38
    jne .err
    mov eax,78
    jmp .err
.bad:
    mov eax,22
.err:
    or qword [rbp+F_FLAGS],1
    ret
.ok:
    and qword [rbp+F_FLAGS],~1
    ret
