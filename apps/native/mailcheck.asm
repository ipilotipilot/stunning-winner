; First-party standalone ELF. Both roles use identical virtual addresses.
bits 64
org 0x8000000000
eh:
    db 0x7f,'ELF',2,1,1,255,0,0,0,0,0,0,0,0
    dw 2,62
    dd 1
    dq main,ph-eh,0
    dd 0x4d590001
    dw 64,56,1,0,0,0
ph: dd 1,5
    dq 0,eh,0,program_end-eh,program_end-eh,4096
main:
    sub rsp,64
    mov eax,5
    mov rdi,rsp
    int 0x80
    cmp eax,32
    jne failure
    cmp dword [rsp+8],65534
    jne failure
    cmp dword [rsp+12],65534
    jne failure
    cmp qword [rsp+24],1
    jne failure
    mov eax,8
    int 0x80
    mov r12,rax
    cmp [rsp+16],rax
    jne failure
    cmp [rsp],rax
    ja receiver
sender:
    ; Permission is tied to the peer, not a guessable arbitrary PID.
    mov eax,6
    mov rdi,[rsp]                      ; our own PID, not our peer
    mov rsi,ping
    mov edx,4
    int 0x80
    cmp rax,-1
    jne failure
    mov eax,6
    mov rdi,r12
    xor edx,edx                        ; zero-length datagrams are not valid
    int 0x80
    cmp rax,-90
    jne failure
    mov rsi,ping
    call send_msg
    call recv_msg
    cmp dword [rsp+32],'pong'
    jne failure
    call restrict_self
    mov edi,71
    jmp done
receiver:
.small:
    mov eax,7
    lea rdi,[rsp+32]
    mov esi,3                          ; too small; message must stay queued
    int 0x80
    cmp rax,-90
    je .retry
    cmp rax,-11
    jne failure
    mov eax,3
    int 0x80
    jmp .small
.retry:
    call recv_msg
    cmp dword [rsp+32],'ping'
    jne failure
    mov rsi,pong
    call send_msg
    call restrict_self
    mov edi,72
    jmp done
; Both roles test their own kernel-issued token before reporting success.
restrict_self:
    mov eax,9
    mov edi,1
    int 0x80
    cmp rax,1
    jne failure
    mov eax,9
    xor edi,edi
    int 0x80
    test rax,rax
    jne failure
    mov eax,9
    mov edi,1
    int 0x80
    cmp rax,-1                   ; dropped right cannot be restored
    jne failure
    mov eax,5
    lea rdi,[rsp+8]
    int 0x80
    cmp eax,32
    jne failure
    cmp qword [rsp+32],0
    jne failure
    mov eax,6
    mov rdi,r12
    mov rsi,ping
    mov edx,4
    int 0x80
    cmp rax,-1                   ; former endpoint is no longer authorized
    jne failure
    mov eax,7
    lea rdi,[rsp+40]
    mov esi,4
    int 0x80
    cmp rax,-1
    jne failure
    ret
send_msg:
    mov eax,6
    mov rdi,r12
    mov edx,4
    int 0x80
    cmp rax,4
    jne failure
    ret
recv_msg:
    mov eax,7
    lea rdi,[rsp+40]
    mov esi,4
    int 0x80
    cmp rax,4
    je .done
    cmp rax,-11
    jne failure
    mov eax,3
    int 0x80
    jmp recv_msg
.done: ret
failure:
    mov edi,99
done:
    mov eax,2
    int 0x80
    ud2
ping db 'ping'
pong db 'pong'
program_end:
