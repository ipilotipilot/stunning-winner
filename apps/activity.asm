; About → Activity Monitor. Only the desktop thread owns the UI; the
; scheduler supplies an IRQ-guarded record copy, never live UI pointers.
%define MON_CAP 96
%define MON_ROWS 12
section .bss
alignb 8
monitor_rows resq MON_CAP*4
section .text
monitor_open db 0
monitor_top dd 0
monitor_total dd 0
monitor_num times 22 db 0
monitor_title db 'Activity Monitor',0
monitor_about db 'Back to About',0
monitor_hint db 'Threads  /  P: processes  /  S: resources  /  PgUp, PgDn',0
monitor_columns db 'Thread ID          State              CPU ticks           Exit code',0
monitor_total_text db 'Snapshot rows: ',0
monitor_more db ' (capacity 96)',0
monitor_unknown db 'Unknown',0
monitor_dash db '-',0
monitor_names dd monitor_unknown,.ready,.running,.sleep,.join,.dead,.input,.paused,.sync
.ready db 'Ready',0
.running db 'Running',0
.sleep db 'Sleeping',0
.join db 'Join wait',0
.dead db 'Exited',0
.input db 'Input wait',0
.paused db 'Suspended',0
.sync db 'Sync wait',0

about_click:
%if STAGE >= 5
    cmp byte [installer_open],0
    jne installer_click
    cmp ebx,264
    jb .normal
    cmp ebx,286
    jae .normal
    cmp byte [monitor_open],0
    je .maybe_inst
    cmp eax,70
    jb .normal
    cmp eax,172
    jae .maybe_inst
    cmp byte [monitor_summary],1
    je monitor_process_toggle
    jmp .normal
.maybe_inst:
    cmp eax,180
    jb .normal
    cmp eax,284
    jae .normal
    cmp byte [monitor_open],0
    je installer_enter
    jmp monitor_summary_toggle
.normal:
%endif
    cmp eax,294
    jb .done
    cmp eax,466
    jae .done
    cmp ebx,264
    jb .done
    cmp ebx,286
    jae .done
    jmp about_toggle
.done:
    ret

about_key:
%if STAGE >= 5
    cmp byte [installer_open],0
    jne installer_key
    cmp byte [monitor_open],0
    jne .monitor_keys
    cmp al,'i'
    je installer_enter
.monitor_keys:
    cmp byte [monitor_open],0
    je .old_key
    cmp al,'p'
    je monitor_process_toggle
    cmp al,'s'
    jne .old_key
    cmp byte [monitor_open],0
    jne monitor_summary_toggle
.old_key:
%endif
    cmp al,'m'
    je about_toggle
    cmp byte [monitor_open],0
    je .done
    cmp ah,0x49
    je .prev
    cmp ah,0x51
    jne .done
    add dword [monitor_top],MON_ROWS
    ret
.prev:
    sub dword [monitor_top],MON_ROWS
    jnc .done
    mov dword [monitor_top],0
.done:
    ret

about_toggle:
    xor byte [monitor_open],1
    mov dword [monitor_top],0
    cmp byte [monitor_open],1
    jne .done
    LOG monitor_title
.done:
    ret

monitor_draw:
%if STAGE >= 5
    cmp byte [monitor_summary],0
    jne monitor_summary_draw
%endif
    pusha
    RECT 0,0,480,304,C_WHITE
    RECT 0,0,480,50,C_PAPER
    UI_TEXT 16,9,monitor_title,C_INK
%if STAGE >= 5
    cmp byte [monitor_process],0
    je .normal_snapshot
    UI_TEXT 16,28,mon_proc_hint,C_MUTED
    mov edi,monitor_rows
    mov esi,MON_CAP
    call kprocess_snapshot
    jmp .have_snapshot
.normal_snapshot:
%endif
    UI_TEXT 16,28,monitor_hint,C_MUTED
    mov edi,monitor_rows
    mov esi,MON_CAP
    call monitor_snapshot
.have_snapshot:
    mov [monitor_total],eax
    sub eax,MON_ROWS
    jnc .max
    xor eax,eax
.max:
    cmp [monitor_top],eax
    jbe .header
    mov [monitor_top],eax
.header:
    RECT 12,56,456,24,C_LIGHT
%if STAGE >= 5
    cmp byte [monitor_process],0
    je .thread_cols
    UI_TEXT 20,62,mon_proc_cols,C_ACCENT
    jmp .common_rows
.thread_cols:
%endif
    UI_TEXT 20,62,monitor_columns,C_ACCENT
.common_rows:
    xor r13d,r13d
.row:
    mov r12d,[monitor_top]
    add r12d,r13d
    cmp r12d,[monitor_total]
    jae .footer
    shl r12d,5
    add r12d,monitor_rows
    imul r14d,r13d,14
    add r14d,83
    test r13d,1
    jz .cells
    RECT 12,r14d,456,14,C_PAPER
.cells:
    mov rax,[r12]
    mov edi,monitor_num
    call decimal64
    UI_TEXT 20,r14d,monitor_num,C_INK
    mov eax,[r12+8]
    cmp eax,8
    jbe .state
    xor eax,eax
.state:
    mov esi,[monitor_names+rax*4]
    mov eax,129
    mov ebx,r14d
    mov edi,C_INK
    call draw_ui_text
    mov rax,[r12+16]
    mov edi,monitor_num
    call decimal64
    UI_TEXT 250,r14d,monitor_num,C_INK
    cmp qword [r12+8],5
    jne .dash
    mov rax,[r12+24]
    mov edi,monitor_num
    call decimal64
    UI_TEXT 358,r14d,monitor_num,C_INK
    jmp .next
.dash:
    UI_TEXT 358,r14d,monitor_dash,C_MUTED
.next:
    inc r13d
    cmp r13d,MON_ROWS
    jb .row
.footer:
    RECT 12,255,456,1,C_LINE
    UI_TEXT 16,269,monitor_total_text,C_MUTED
    mov eax,[monitor_total]
    mov edi,monitor_num
    call decimal64
    UI_TEXT 110,269,monitor_num,C_INK
    cmp dword [monitor_total],MON_CAP
    jne .button
    UI_TEXT 134,269,monitor_more,C_MUTED
.button:
%if STAGE >= 5
    BUTTON 180,264,104,mon_resources
%endif
    BUTTON 294,264,172,monitor_about
    popa
    ret

monitor_snapshot:
%ifdef MYOS_P2_KTHREAD_SNAPSHOT
    jmp kthread_snapshot
%else
    ; Shared only with the older independent Desktop test image.
    pushfq
    cli
    xor eax,eax
    xor edx,edx
.loop:
    cmp rax,rsi
    jae .done
    movzx ecx,byte [kt_state+rdx]
    test ecx,ecx
    jz .next
    mov [rdi+8],rcx
    mov rcx,[kt_id+rdx*8]
    mov [rdi+0],rcx
    mov rcx,[kt_time+rdx*8]
    mov [rdi+16],rcx
    mov rcx,[kt_exit_code+rdx*8]
    mov [rdi+24],rcx
    add rdi,32
    inc eax
.next:
    inc edx
    cmp edx,KTHREAD_SLOTS
    jb .loop
.done:
    popfq
    ret
%endif

%if STAGE >= 5
monitor_summary db 0
mon_resources db 'Resources',0
monitor_process db 0
mon_proc_hint db 'Native processes  /  P: threads  /  PgUp, PgDn',0
mon_proc_cols db 'Process ID         State              CPU ticks           Exit code',0
mon_procs db 'Processes',0
mon_busy db 'Boot CPU busy (sample, %)',0
mon_sample_wait db 'Sampling...',0
mon_last_total dq 0
mon_last_idle dq 0
mon_pct dd -1
monitor_process_toggle:
    mov byte [monitor_summary],0
    xor byte [monitor_process],1
    mov dword [monitor_top],0
    cmp byte [monitor_process],0
    je .done
    LOG mon_procs
.done:
    ret
mon_threads db 'Threads',0
mon_machine db 'SYSTEM RESOURCES',0
mon_cpu db 'Processor',0
mon_free db 'PMM free pages',0
mon_totalram db 'E820 usable RAM (KiB)',0
mon_heap db 'Live kernel heap (bytes)',0
mon_sched db 'Scheduler snapshot (rows)',0
mon_uptime db 'System uptime (seconds)',0
mon_kind db 'Live kernel counters   /   S: switch panel',0
monitor_summary_toggle:
    mov byte [monitor_process],0
    xor byte [monitor_summary],1
    cmp byte [monitor_summary],0
    je .done
    LOG mon_machine
.done:
    ret
%macro MP3_VALUE 3
    mov rax,%3
    mov edi,monitor_num
    call decimal64
    UI_TEXT 24,%1,%2,C_MUTED
    UI_TEXT 284,%1,monitor_num,C_INK
%endmacro
monitor_summary_draw:
    pusha
    RECT 0,0,480,304,C_WHITE
    RECT 0,0,480,56,C_PAPER
    UI_TEXT 16,10,mon_machine,C_ACCENT
    UI_TEXT 16,31,mon_kind,C_MUTED
    UI_TEXT 24,62,mon_cpu,C_MUTED
    mov eax,24
    mov ebx,79
    mov ecx,52
    mov edi,C_INK
    mov esi,cpu_vendor
    call draw_text_n
    RECT 18,99,444,1,C_LINE
    mov rax,[ram_bytes]
    shr rax,10
    MP3_VALUE 109,mon_totalram,rax
    MP3_VALUE 132,mon_free,[pmm_free]
    MP3_VALUE 155,mon_heap,[heap_used]
    ; Read total and idle atomically. The Preview 2 UP scheduler creates
    ; a non-reapable idle thread at TID 2 before running other threads.
    pushfq
    cli
    mov esi,MON_CAP
    mov edi,monitor_rows
    call monitor_snapshot
    mov r8,[ticks]
    mov r9d,eax
    xor ecx,ecx
.findidle:
    cmp ecx,r9d
    jae .restored
    imul edx,ecx,32
    cmp qword [monitor_rows+rdx],2
    je .foundidle
    inc ecx
    jmp .findidle
.foundidle:
    mov r10,[monitor_rows+rdx+16]
    mov r11,[mon_last_total]
    test r11,r11
    jz .save
    mov rax,r8
    sub rax,r11
    cmp rax,TIMER_HZ
    jb .restored
    mov rcx,rax
    mov rdx,r10
    sub rdx,[mon_last_idle]
    sub rax,rdx
    jc .save
    imul rax,100
    xor edx,edx
    div rcx
    mov [mon_pct],eax
.save:
    mov [mon_last_total],r8
    mov [mon_last_idle],r10
.restored:
    popfq
    MP3_VALUE 178,mon_sched,r9
    mov eax,[seconds]
    MP3_VALUE 201,mon_uptime,rax
    cmp dword [mon_pct],0
    jl .no_sample
    mov eax,[mon_pct]
    MP3_VALUE 224,mon_busy,rax
    jmp .footer
.no_sample:
    UI_TEXT 24,224,mon_busy,C_MUTED
    UI_TEXT 284,224,mon_sample_wait,C_INK
.footer:
    RECT 12,253,456,1,C_LINE
    BUTTON 70,264,102,mon_procs
    BUTTON 180,264,104,mon_threads
    BUTTON 294,264,172,monitor_about
    popa
    ret
%endif
