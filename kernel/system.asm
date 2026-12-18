; RAX unsigned -> RDI, ends on NUL. decimal takes EAX.
decimal:
    mov eax,eax
decimal64:
    push rbx
    push rcx
    push rdx
    mov ebx,10
    xor ecx,ecx
.divide:
    xor edx,edx
    div rbx
    push rdx
    inc ecx
    test rax,rax
    jnz .divide
.emit:
    pop rax
    add al,'0'
    stosb
    loop .emit
    mov byte [rdi],0
    pop rdx
    pop rcx
    pop rbx
    ret
u16_to_str:
    pusha
    call decimal
    popa
    ret
append_string:
    lodsb
    stosb
    test al,al
    jnz append_string
    ret

identify:
    mov eax,file_end
    sub eax,KERNEL_PHYS
    mov edi,kernel_value
    call decimal
    mov esi,kernel_unit
    call append_string
    mov rax,[ram_bytes]
    shr rax,10
    mov edi,ram_value
    call decimal64
    mov esi,ram_suffix
    call append_string
    mov eax,0x80000000
    cpuid
    cmp eax,0x80000004
    jb .vendor
    mov edi,cpu_vendor
    mov ebp,0x80000002
.loop:
    mov eax,ebp
    cpuid
    stosd
    mov eax,ebx
    stosd
    mov eax,ecx
    stosd
    mov eax,edx
    stosd
    inc ebp
    cmp ebp,0x80000005
    jb .loop
    jmp .features
.vendor:
    xor eax,eax
    cpuid
    mov [cpu_vendor],ebx
    mov [cpu_vendor+4],edx
    mov [cpu_vendor+8],ecx
.features:
    mov edi,features_tail
    mov ebp,BI
%macro FEATURE 3
    test dword [rbp+%1-BI],1<<%2
    jz %%skip
    mov esi,%3
    call append_string
    dec edi
%%skip:
%endmacro
    FEATURE BI_CPUID,23,name_mmx
    FEATURE BI_CPUID,25,name_sse
    FEATURE BI_CPUID,26,name_sse2
    FEATURE BI_CPU_ECX,0,name_sse3
    FEATURE BI_CPU_ECX,9,name_ssse3
    FEATURE BI_CPU_ECX,19,name_sse41
    FEATURE BI_CPU_ECX,20,name_sse42
    FEATURE BI_EXT,20,name_nx
    LOG sys_cpu
    LOG sys_features
    LOG sys_memory
    LOG sys_kernel
    ret

sys_reboot:
%if STAGE >= 5
    mov esi,.confirmed
    cmp byte [editor_dirty],0
    jne editor_confirm
.confirmed:
%endif
    LOG msg_reboot
    cli
    mov al,0xfe
    out 0x64,al
    mov dx,0xcf9
    mov al,6
    out dx,al
    jmp stop_cpu
sys_halt:
%if STAGE >= 5
    mov esi,.confirmed
    cmp byte [editor_dirty],0
    jne editor_confirm
.confirmed:
%endif
    LOG msg_halt
%if STAGE >= 4
    mov dword [origin_x],0
    mov dword [origin_y],0
    RECT 0,0,[desk_w],[desk_h],C_DARK
    TEXT 20,46,msg_halt,C_WHITE
    call present
%endif
    jmp stop_cpu
msg_halt db 'MyOS halted. You can close the virtual machine.',0
msg_reboot db 'Restarting MyOS',0
sys_cpu db 'x86-64 Long Mode / '
cpu_vendor times 49 db 0
sys_kernel db 'Kernel: '
kernel_value times 24 db 0
kernel_unit db ' bytes',0
sys_memory db 'RAM: '
ram_value times 36 db 0
ram_suffix db ' KiB usable',0
sys_features db 'CPU: LM PAE'
features_tail times 96 db 0
name_mmx db ' MMX',0
name_sse db ' SSE',0
name_sse2 db ' SSE2',0
name_sse3 db ' SSE3',0
name_ssse3 db ' SSSE3',0
name_sse41 db ' SSE4.1',0
name_sse42 db ' SSE4.2',0
name_nx db ' NX',0
