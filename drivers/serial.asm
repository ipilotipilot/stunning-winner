serial_init:
    mov dx,0x3ff
    mov al,0x5a
    out dx,al
    in al,dx
    cmp al,0x5a
    sete [serial_present]
    mov dx,0x3fb
    mov al,0x80
    out dx,al
    mov dx,0x3f8
    mov al,1
    out dx,al
    inc dx
    xor al,al
    out dx,al
    mov dx,0x3fb
    mov al,3
    out dx,al
    ret

serial_log:
    pusha
.next:
    lodsb
    test al,al
    jz .end
    call serial_char
    jmp .next
.end:
    mov al,13
    call serial_char
    mov al,10
    call serial_char
    popa
    ret

serial_char:
    cmp byte [logging_boot],0
    je .send
    mov ecx,[log_count]
    cmp ecx,4095
    jae .send
    mov [boot_log+rcx],al
    inc dword [log_count]
.send:
    cmp byte [serial_present],0
    je .done
    mov ah,al
    mov dx,0x3fd
    mov ecx,4096
.wait:
    in al,dx
    test al,32
    jnz .ready
    loop .wait
    ret
.ready:
    mov dx,0x3f8
    mov al,ah
    out dx,al
.done:
    ret

; Single line with hexadecimal RAX and label RSI.
log_hex:
    pusha
    mov rbx,rax
    mov edi,diag_line
.name:
    lodsb
    test al,al
    jz .value
    stosb
    jmp .name
.value:
    mov ecx,16
.digit:
    rol rbx,4
    mov al,bl
    and al,15
    add al,'0'
    cmp al,'9'
    jbe .store
    add al,7
.store:
    stosb
    loop .digit
    mov byte [rdi],0
    LOG diag_line
    popa
    ret

serial_present db 0
logging_boot db 1
log_count dd 0
section .bss
boot_log resb 4096
diag_line resb 128
section .text
