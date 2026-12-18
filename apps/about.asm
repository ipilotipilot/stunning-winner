about_draw:
%if STAGE >= 5
    cmp byte [installer_open],0
    jne installer_draw
%endif
    cmp byte [monitor_open],0
    jne monitor_draw
    RECT 0,0,480,304,C_WHITE
    RECT 0,0,480,55,C_PAPER
    mov ebp,APP_ABOUT
    add dword [origin_x],16
    add dword [origin_y],9
    call draw_icon
    sub dword [origin_x],16
    sub dword [origin_y],9
    TEXT 66,12,sys_version,C_INK
    TEXT 66,30,about_arch,C_ACCENT
    mov eax,16
    mov ebx,65
    mov esi,cpu_vendor
    mov ecx,56
    mov edi,C_INK
    call draw_text_n
    TEXT 16,86,sys_features,C_MUTED
    RECT 16,108,448,1,C_LINE
    TEXT 16,119,sys_memory,C_INK
    TEXT 16,141,sys_kernel,C_INK
    mov rax,[pmm_free]
    shl rax,2
    mov edi,about_free_val
    call decimal64
    mov esi,about_kib
    call append_string
    TEXT 16,163,about_free,C_INK
    mov rax,[ram_bytes]
    shr rax,10
    mov rcx,[pmm_free]
    shl rcx,2
    sub rax,rcx
    mov edi,about_used_val
    call decimal64
    mov esi,about_kib
    call append_string
    TEXT 244,163,about_used,C_INK
    mov rax,[vmm_count]
    shl rax,2
    mov edi,about_vm_val
    call decimal64
    mov esi,about_kib
    call append_string
    TEXT 16,185,about_vm,C_INK
    mov rax,[heap_used]
    mov edi,about_heap_val
    call decimal64
    mov esi,kernel_unit
    call append_string
    TEXT 16,207,about_heap,C_INK
    RECT 16,229,448,1,C_LINE
    mov eax,[current_mode]
    call mode_format
    TEXT 16,241,mode_text,C_ACCENT
    TEXT 244,241,sys_date,C_MUTED
    TEXT 16,270,sys_uptime,C_INK
%if STAGE >= 5
    BUTTON 180,264,104,inst_button
%endif
    BUTTON 294,264,172,monitor_title
    ret
about_arch db 'x86-64  /  Long Mode  /  MyFS3',0
about_free db 'Free: '
about_free_val times 28 db 0
about_used db 'Used: '
about_used_val times 28 db 0
about_vm db 'Mapped beyond 4 MiB (incl. LFB): '
about_vm_val times 28 db 0
about_heap db 'Kernel heap in use: '
about_heap_val times 28 db 0
about_kib db ' KiB',0

%include "apps/activity.asm"
%if STAGE >= 5
%include "apps/installer.asm"
%endif
