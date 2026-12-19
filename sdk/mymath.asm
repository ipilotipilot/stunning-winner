; An original relocatable Win64 export-only DLL. No runtime, CRT or DllMain.
bits 64
default rel
org 0x180000000
%define RVA(sym) ((sym)-$$)
    db 'MZ'
    times 60-($-$$) db 0
    dd RVA(nt)
    times 128-($-$$) db 0
nt: db 'PE',0,0
    dw 0x8664,3
    dd 0,0,0
    dw 240,0x2022
    dw 0x20b,0
    dd 4096,8192,0,0,4096
    dq 0x180000000
    dd 4096,4096
    dw 6,0,0,0,6,0
    dd 0,0x4000,0x1000,0
    dw 3,0x140
    dq 0x100000,0x1000,0x100000,0x1000
    dd 0,16
    dd RVA(directory),export_end-directory
    times 4 dq 0
    dd RVA(relocs),12
    times 10 dq 0
    db '.text',0,0,0
    dd 4096,4096,4096,4096,0,0
    dw 0,0
    dd 0x60000020
    db '.edata',0,0
    dd 4096,8192,4096,8192,0,0
    dw 0,0
    dd 0x40000040
    db '.reloc',0,0
    dd 4096,12288,4096,12288,0,0
    dw 0,0
    dd 0x42000040
    times 4096-($-$$) db 0
multiply_add:
    mov rax,[multiplier]
    mov rax,[rax]
    imul rdx,rax
    mov rax,rcx
    imul rax,rdx
    add rax,r8
    ret
    times 8192-($-$$) db 0
multiplier dq one
one dq 1
directory:
    dd 0,0,0,RVA(dll),1,1,1,RVA(functions),RVA(names),RVA(ordinals)
functions dd RVA(multiply_add)
names dd RVA(symbol)
ordinals dw 0
dll db 'mymath.dll',0
symbol db 'MultiplyAdd',0
export_end:
    times 12288-($-$$) db 0
relocs dd 8192,12
    dw 0xa000,0
    times 16384-($-$$) db 0
