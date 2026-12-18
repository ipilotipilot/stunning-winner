; Genuine PE32+ console example, independent Win64 ABI calls.
; The absolute string pointer forces a DIR64 relocation on rebase.
bits 64
default rel
%define IMAGE_BASE 0x140000000
%define RVA(sym) ((sym)-$$)
org IMAGE_BASE
    db 'MZ'
    times 60-($-$$) db 0
    dd RVA(nt)
    times 128-($-$$) db 0
nt: db 'PE',0,0
    dw 0x8664,3
    dd 0,0,0
    dw 240,0x22
optional_header:
    dw 0x20b,0
    dd 0x1000,0x2000,0,RVA(start),0x1000
    dq IMAGE_BASE
    dd 0x1000,0x1000
    dw 6,0,0,0,6,0
    dd 0,0x4000,0x1000,0
    dw 3,0x140
    dq 0x100000,0x1000,0x100000,0x1000
    dd 0,16
    dq 0
    dd RVA(import),40
    times 3 dq 0
    dd RVA(relocs),12
    times 6 dq 0
    dd RVA(iat),32
    times 3 dq 0
    db '.text',0,0,0
    dd 4096,4096,4096,4096,0,0
    dw 0,0
    dd 0x60000020
    db '.data',0,0,0
    dd 4096,8192,4096,8192,0,0
    dw 0,0
    dd 0xc0000040
    db '.reloc',0,0
    dd 4096,12288,4096,12288,0,0
    dw 0,0
    dd 0x42000040
    times 4096-($-$$) db 0
start:
    sub rsp,40
    mov ecx,-11
    call [iat]
    mov rcx,rax
    mov rdx,[ptr_message]
    mov r8d,message_end-message
    lea r9,[written]
    mov qword [rsp+32],0
    call [iat+8]
    xor ecx,ecx
    call [iat+16]
    ud2
    times 8192-($-$$) db 0
ptr_message dq message
written dd 0
message db 'Windows PE32+ WriteFile OK',10
message_end:
align 8
import dd RVA(thunks),0,0,RVA(dll),RVA(iat)
    times 5 dd 0
thunks dq RVA(get_handle),RVA(write_file),RVA(exit_process),0
iat dq RVA(get_handle),RVA(write_file),RVA(exit_process),0
dll db 'KERNEL32.dll',0
align 2
get_handle dw 0
    db 'GetStdHandle',0
align 2
write_file dw 0
    db 'WriteFile',0
align 2
exit_process dw 0
    db 'ExitProcess',0
    times 12288-($-$$) db 0
relocs dd 8192,12
    dw 0xa000,0
    times 16384-($-$$) db 0
