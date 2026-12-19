; Same arithmetic loop, two OS calling conventions. COUNT can be changed
; by the test without changing the loader or the operating system.
%ifndef COUNT
%define COUNT 92531
%endif
    mov ecx,COUNT
    xor eax,eax
.sum:
    add rax,rcx
    dec ecx
    jnz .sum
    sub rsp,48
    lea rsi,[rsp+31]
    mov byte [rsi],10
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
    mov r12,rdx
    mov eax,WRITE_CALL
    mov edi,1
    syscall
    cmp rax,r12
    setne dil
    movzx edi,dil
    mov eax,EXIT_CALL
    syscall
    ud2
