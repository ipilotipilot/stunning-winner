bits 64
default rel
org 0x100000
%include "include/myos.inc"
%macro M5_scanout 0
%ifdef MOUSE_TRACE_P5
    call m5_scanout
%endif
%endmacro
entry:
    cli
    cld
    cmp rdi,BI
    jne stop_cpu
    cmp dword [rdi],'MY64'
    jne stop_cpu
    mov r15,rdi
    mov edi,bss_start
    mov ecx,kernel_end
    cmp ecx,0x300000          ; end of checked E820 span
    ja stop_cpu
    sub ecx,edi
    xor eax,eax
    rep stosb
    mov edi,stack_start
    mov eax,0xa55aa55a
    mov ecx,8192
    rep stosd
    mov esp,stack_top
    mov [r15+104],rsp
    mov dword [r15+120],kernel_end
    mov eax,kernel_end
    sub eax,KERNEL_PHYS
    mov [r15+RANGES-BI+24],eax
    call serial_init
    LOG sys_version
    mov ecx,0xc0000080
    rdmsr
    test eax,1<<10
    jz stop_cpu
    mov esi,entry_mode
    call log_hex
    mov eax,[r15+BI_MAP_COUNT-BI]
    mov esi,entry_map
    call log_hex
    mov eax,[r15+BI_MODE_COUNT-BI]
    mov esi,entry_modes
    call log_hex
%if STAGE >= 2
    call interrupt_init
    call memory_init
    call timer_init
    call identify
    sti
    call memory_test
    LOG core_ok
%endif
%if STAGE >= 3
    call fs_init
    jnc .mounted
    mov esi,[fs_error]
    mov [startup_error],esi
    call serial_log
    jmp .devices
.mounted:
    LOG mount_ok
%ifdef FS_TEST
    call fs_test
%endif
.devices:
    call input_init
    mov al,0xf8
    out 0x21,al
    mov al,0xef
    out 0xa1,al
%endif
%if STAGE >= 4
    call video_init
    call render
    call scheduler_init
%ifdef RT_VFS
    call mv_init
%endif
    LOG ready
    mov byte [logging_boot],0
.loop:
    mov byte [redraw],0
    mov byte [cursor_moved],0
%ifdef RUNTIME
    call rt_poll
    call sh_foreground_poll
%endif
    call timer_poll
    call display_poll
    call poll_mouse
    call poll_key
%ifdef MOUSE_TRACE_P5
    call m5_drain             ; desktop only, with interrupts enabled
%endif
    cmp byte [redraw],0
    je .cursor
    call render
    M5_scanout
    jmp .loop
.cursor:
    cmp byte [cursor_moved],0
    je .idle
    call move_cursor
    M5_scanout
    jmp .loop
.idle:
    cmp byte [p5_anim_id],NONE
    je .sleep
    pause                    ; bounded active animation; poll both input queues
    jmp .loop
.sleep:
%ifdef RUNTIME
    cmp byte [rt_work],0
    jne .loop
%endif
    cli
    call input_pending
    jnz .resume
    call scheduler_desktop_wait       ; atomic against input IRQ after predicate
.resume:
    sti
    jmp .loop
%endif
    LOG stage_ok
%if STAGE == 3
.io:
    sti
    hlt
    call poll_mouse
    call poll_key
    jmp .io
%endif
stop_cpu:
    cli
    hlt
    jmp stop_cpu

entry_mode db 'x86-64 Long Mode EFER=',0
entry_map db 'E820 entries=',0
entry_modes db 'VBE modes=',0
stage_ok db 'Boot stage OK',0
core_ok db 'Memory and interrupts OK',0
mount_ok db 'MyFS3 mounted',0
sys_version db 'MyOS V0.4',0
ready db 'Desktop ready',0
redraw db 0
startup_error dd 0
%if STAGE < 5
term_cwd dd 0
files_cwd dd 0
%endif
section .bss align=4096
bss_start:
stack_guard resb 4096
alignb 16
stack_start resb 32768
stack_top:
term_scratch resb 8193
section .text
%include "drivers/serial.asm"
%if STAGE >= 2
%include "kernel/interrupts.asm"
%if STAGE >= 4
%include "kernel/scheduler.asm"
%endif
%include "memory/memory.asm"
%include "kernel/system.asm"
%include "drivers/time.asm"
%include "kernel/utf8.asm"
%endif
%if STAGE >= 3
%include "drivers/disk.asm"
%include "fs/fs.asm"
%include "drivers/input.asm"
%ifdef FS_TEST
%include "tests/fs_driver.asm"
%endif
%endif
%if STAGE >= 4
%include "graphics/video.asm"
%include "graphics/draw.asm"
%include "graphics/font.asm"
%include "graphics/cyrillic.asm"
%include "gui/desktop.asm"
%include "gui/windows.asm"
%include "apps/about.asm"
%include "apps/settings.asm"
%endif
%if STAGE >= 5
%include "apps/files.asm"
%include "apps/editor.asm"
%include "apps/terminal.asm"
%include "kernel/runtime.asm"
%elif STAGE == 4
; The display-only checkpoint includes Settings and About.
files_draw:
editor_draw:
term_draw:
files_click:
editor_click:
term_click:
files_key:
editor_key:
term_key:
files_context:
files_cancel:
    ret
editor_close:
    jmp window_close
%endif
section .bss
alignb 4096
kernel_end:
section .text
file_end:
