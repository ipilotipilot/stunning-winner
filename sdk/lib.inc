; Minimal user-mode library. Callee-saved registers follow SysV AMD64.
; my_puts(RDI = C string) -> RAX host-independent return value.
my_puts:
    mov rsi,rdi
    xor edx,edx
.count:
    cmp byte [rsi+rdx],0
    je .write
    inc edx
    jmp .count
.write:
    mov edi,STDOUT
    mov eax,SYS_write
    syscall
    ret

; my_exit(EDI = process status).
my_exit:
    mov eax,SYS_exit
    syscall
    ud2

; Unsigned decimal line to stdout. RDI=value, no libc.
my_print_u64:
    sub rsp,32
    lea rsi,[rsp+31]
    mov byte [rsi],10
    mov rax,rdi
    mov r8d,10
.digit:
    xor edx,edx
    div r8
    add dl,'0'
    dec rsi
    mov [rsi],dl
    test rax,rax
    jnz .digit
    lea rdx,[rsp+32]
    sub rdx,rsi
    mov edi,STDOUT
    mov eax,SYS_write
    syscall
    add rsp,32
    ret

; Aligned dword initialized to zero. Switch to a runnable sibling after
; bounded spinning. Works even if the owner was preempted on one CPU.
my_spin_lock:
.retry:
    mov eax,1
    xchg [rdi],eax
    test eax,eax
    jz .done
    mov ecx,64
.poll:
    pause
    cmp dword [rdi],0
    je .retry
    loop .poll
    mov eax,SYS_yield
    syscall
    jmp .retry
.done:
    ret
my_spin_unlock:
    mov dword [rdi],0
    ret
