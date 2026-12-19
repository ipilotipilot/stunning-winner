; Normal PE32+ for Windows console. Both IAT and GetProcAddress call the
; same third-party export. The result is calculated on a spawned thread.
bits 64
default rel
%define IMAGE_BASE 0x140000000
org IMAGE_BASE
%define RVA(sym) ((sym)-$$)
%ifndef FACTOR
%define FACTOR 3
%endif
%ifndef COUNT
%define COUNT 10000
%endif
    db 'MZ'
    times 60-($-$$) db 0
    dd RVA(nt)
    times 128-($-$$) db 0
nt: db 'PE',0,0
    dw 0x8664,3
    dd 0,0,0
    dw 240,0x22
    dw 0x20b,0
    dd 4096,8192,0,RVA(start),4096
    dq IMAGE_BASE
    dd 4096,4096
    dw 6,0,0,0,6,0
    dd 0,0x4000,0x1000,0
    dw 3,0x140
    dq 0x100000,0x1000,0x100000,0x1000
    dd 0,16
    dq 0
    dd RVA(import),60
    times 3 dq 0
    dd RVA(relocs),12
    times 6 dq 0
    dd RVA(iat),end_iat-iat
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
    sub rsp,72
    mov ecx,1979
    mov edx,347
    mov r8d,97
    call [MultiplyAdd]
    mov [result],rax
    mov rcx,[dll_ptr]
    call [LoadLibraryA]
    test rax,rax
    jz bad
    mov rcx,rax
    lea rdx,[sMultiplyAdd+2]
    call [GetProcAddress]
    test rax,rax
    jz bad
    mov [fn],rax
    xor ecx,ecx
    mov edx,4096
    mov r8d,0x3000
    mov r9d,4
    call [VirtualAlloc]
    test rax,rax
    jz bad
    mov [page],rax
    mov qword [rax],COUNT
    mov r9,rax
    xor ecx,ecx
    xor edx,edx
    lea r8,[worker]
    mov qword [rsp+32],0
    lea rax,[tid]
    mov [rsp+40],rax
    call [CreateThread]
    test rax,rax
    jz bad
    mov [handle],rax
    mov rcx,rax
    mov edx,-1
    call [WaitForSingleObject]
    test eax,eax
    jnz bad
    mov rcx,[handle]
    call [CloseHandle]
    test eax,eax
    jz bad
    mov rcx,[page]
    xor edx,edx
    mov r8d,0x8000
    call [VirtualFree]
    test eax,eax
    jz bad
    mov ecx,-11
    call [GetStdHandle]
    mov rcx,rax
    mov rax,[result]
    lea r9,[output+31]
    mov byte [r9],10
    mov r8d,1
    mov r10d,10
.digit:
    xor edx,edx
    div r10
    add dl,'0'
    dec r9
    mov [r9],dl
    inc r8d
    test rax,rax
    jnz .digit
    mov rdx,r9
    lea r9,[written]
    mov qword [rsp+32],0
    call [WriteFile]
    test eax,eax
    jz bad
    xor ecx,ecx
    call [ExitProcess]
bad:
    mov ecx,99
    call [ExitProcess]
    ud2
worker:
    push r12
    sub rsp,32
    mov r12,[rcx]
    mov ecx,1
    call [Sleep]
.loop:
    mov rcx,r12
    mov edx,FACTOR
    mov r8,[result]
    call [fn]
    mov [result],rax
    dec r12
    jnz .loop
    xor eax,eax
    add rsp,32
    pop r12
    ret
    times 8192-($-$$) db 0
dll_ptr dq lib
result dq 0
fn dq 0
page dq 0
handle dq 0
written dd 0
tid dd 0
output times 32 db 0
import dd RVA(thunks),0,0,RVA(core),RVA(iat)
    dd RVA(import_math),0,0,RVA(lib),RVA(MultiplyAdd)
    times 5 dd 0
align 8
%define IMPORTS GetStdHandle,WriteFile,ExitProcess,LoadLibraryA,GetProcAddress,CreateThread,WaitForSingleObject,CloseHandle,VirtualAlloc,VirtualFree,Sleep
%macro NAMES 1-*
%rep %0
    dq RVA(s %+ %1)
%rotate 1
%endrep
    dq 0
%endmacro
thunks:
    NAMES IMPORTS
import_math dq RVA(sMultiplyAdd),0
%macro TABLE 1-*
%rep %0
%1 dq RVA(s %+ %1)
%rotate 1
%endrep
    dq 0
%endmacro
iat:
    TABLE IMPORTS
MultiplyAdd dq RVA(sMultiplyAdd),0
end_iat:
core db 'KERNEL32.dll',0
lib db 'mymath.dll',0
%macro SYMBOLS 1-*
%rep %0
    %defstr __n %1
    align 2, db 0
s %+ %1 dw 0
    db __n,0
%rotate 1
%endrep
%endmacro
    SYMBOLS IMPORTS,MultiplyAdd
    times 12288-($-$$) db 0
relocs dd 8192,12
    dw 0xa000,0
    times 16384-($-$$) db 0
