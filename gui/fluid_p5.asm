; Preview 5: actual window state, Dock launches, and indexed miniature surfaces.
; Geometry is always in logical units. P5 never changes VGA geometry itself.
%define P5_MAX 1
%define P5_FULL 2
%if STAGE >= 5
%ifdef MYOS_P5_MYFS_TRASH
%define P5_DOCK_TRASH 1
%endif
%endif
%ifdef P5_DOCK_TRASH
%define P5_SLOTS 8
%else
%define P5_SLOTS 7
%endif
%define P5_STEP 78
p5_mode times APP_COUNT db 0
p5_before_full times APP_COUNT db 0
p5_saved_x times APP_COUNT dd 0
p5_saved_y times APP_COUNT dd 0
p5_saved_w times APP_COUNT dd 0
p5_saved_h times APP_COUNT dd 0
p5_last_title db NONE
p5_last_tick dd 0
p5_last_x dd 0
p5_last_y dd 0
p5_restore_start:
    ; ESI=app; minimized apps restore via their own saved thumbnail.
    cmp byte [minimized+esi],0
    jne p5_anim_restore
    cmp byte [p5_anim_id],NONE
    je .end
    cmp byte [p5_anim_id],sil
    je .end
    mov byte [p5_anim_id],NONE
.end: ret

p5_layout_reset:
    ; A mode/scale switch re-establishes window geometry via layout below.
    pusha
    mov edi,p5_mode
    xor eax,eax
    mov ecx,APP_COUNT
    rep stosb
    mov byte [p5_last_title],NONE
    mov byte [p5_anim_id],NONE
    popa
    ret

p5_close_state:
    pusha
    cmp byte [p5_anim_id],sil
    jne .mode
    mov byte [p5_anim_id],NONE
.mode:
    mov edi,[p5_thumbs+rsi*4]
    test edi,edi
    jz .no_surf
    mov dword [p5_thumbs+rsi*4],0
    push rsi
    call kfree
    pop rsi
.no_surf:
    cmp byte [p5_mode+rsi],0
    je .done
    shl esi,2
    call p5_normal_geo
.done:
    popa
    ret

p5_full_active:
    ; CF=1 only if the active window has an exclusive fullscreen scene.
    push rax
    movzx eax,byte [active]
    cmp al,NONE
    je .no
    cmp al,[p5_anim_id]
    je .no
    cmp byte [p5_mode+rax],P5_FULL
    jne .no
    pop rax
    stc
    ret
.no: pop rax
    clc
    ret

p5_normal_geo:
    mov eax,[p5_saved_x+rsi]
    mov [win_x+rsi],eax
    mov eax,[p5_saved_y+rsi]
    mov [win_y+rsi],eax
    mov eax,[p5_saved_w+rsi]
    mov [win_w+rsi],eax
    mov eax,[p5_saved_h+rsi]
    mov [win_h+rsi],eax
    mov eax,esi
    shr eax,2
    mov byte [p5_mode+rax],0
    ret

p5_window_mode:
    ; ESI=app*4; DL=requested state; preserve original geometry across
    ; normal -> workspace-max -> fullscreen -> workspace-max -> normal.
    mov ecx,esi
    shr ecx,2
    cmp byte [p5_mode+rcx],0
    jne .known
    mov eax,[win_x+rsi]
    mov [p5_saved_x+rsi],eax
    mov eax,[win_y+rsi]
    mov [p5_saved_y+rsi],eax
    mov eax,[win_w+rsi]
    mov [p5_saved_w+rsi],eax
    mov eax,[win_h+rsi]
    mov [p5_saved_h+rsi],eax
.known:
    mov al,[p5_mode+rcx]
    cmp dl,P5_FULL
    jne .workspace
    cmp al,dl
    je .exitfull
    mov [p5_before_full+rcx],al
    mov [p5_mode+rcx],dl
    mov dword [win_x+rsi],0
    mov dword [win_y+rsi],0
    mov eax,[desk_w]
    mov [win_w+rsi],eax
    mov eax,[desk_h]
    mov [win_h+rsi],eax
    LOG p5_msg_full
    jmp .done
.exitfull:
    cmp byte [p5_before_full+rcx],P5_MAX
    je .setmax
    jmp .normal
.workspace:
    cmp al,P5_FULL
    je .done
    cmp al,P5_MAX
    je .normal
.setmax:
    mov byte [p5_mode+rcx],P5_MAX
    mov dword [win_x+rsi],1
    mov dword [win_y+rsi],28
    mov eax,[desk_w]
    sub eax,3
    mov [win_w+rsi],eax
    mov eax,[desk_h]
    sub eax,109
    mov [win_h+rsi],eax
    LOG p5_msg_max
    jmp .done
.normal:
    call p5_normal_geo
    LOG p5_msg_normal
.done:
    mov byte [p5_last_title],NONE
    mov byte [dragging],NONE
    mov byte [redraw],1
    ret

p5_title_click:
    pusha
    mov ecx,[ticks]
    cmp sil,[p5_last_title]
    jne .first
    sub ecx,[p5_last_tick]
    cmp ecx,TIMER_HZ/2
    ja .first
    mov eax,[mouse_x]
    sub eax,[p5_last_x]
    add eax,4
    cmp eax,8
    ja .first
    mov eax,[mouse_y]
    sub eax,[p5_last_y]
    add eax,4
    cmp eax,8
    ja .first
    mov dl,P5_MAX
    call p5_window_mode
    popa
    stc
    ret
.first:
    mov [p5_last_title],sil
    mov eax,[ticks]
    mov [p5_last_tick],eax
    mov eax,[mouse_x]
    mov [p5_last_x],eax
    mov eax,[mouse_y]
    mov [p5_last_y],eax
    popa
    clc
    ret
p5_fullscreen:
    mov dl,P5_FULL
    jmp p5_window_mode

p5_dock_hit:
    ; EAX and EBX are logical pointer coordinates; clear carry if on a slot.
    sub ebx,[desk_h]
    add ebx,76
    cmp ebx,66
    jae .miss
    sub eax,[center_x]
    sub eax,7
    cmp eax,P5_SLOTS*P5_STEP
    jae .miss
    xor edx,edx
    mov ecx,P5_STEP
    div ecx
    clc
    ret
.miss:
    stc
    ret

p5_dock_open:
    movzx eax,byte [p5_order+rax]
%ifdef P5_DOCK_TRASH
    cmp eax,7
    je files_open_trash
%endif
    cmp eax,3
    jb window_open
    cmp eax,3
    je .about
    cmp eax,4
    je open_settings
    cmp eax,5
    je .monitor
%if STAGE >= 5
    call installer_enter
%endif
    jmp open_about
.about:
%if STAGE >= 5
    call installer_exit
%endif
    mov byte [monitor_open],0
    jmp open_about
.monitor:
%if STAGE >= 5
    call installer_exit
%endif
    mov byte [monitor_open],1
    mov dword [monitor_top],0
    LOG monitor_title
    jmp open_about

p5_dock_slot_for_app:
    ; EAX app -> EAX slot. About, Monitor, Installer share a shell in P4.
    cmp eax,APP_COUNT
    jae .done
    cmp eax,APP_ABOUT
    jne .ordinary
%if STAGE >= 5
    cmp byte [installer_open],0
    jne .installer
%endif
    cmp byte [monitor_open],0
    jne .monitor
.ordinary:
    movzx eax,byte [p5_reverse+rax]
.done: ret
.installer: mov eax,6
    ret
.monitor: mov eax,1
    ret

p5_dock_draw:
    mov eax,[center_x]
    add eax,3
    mov [origin_x],eax
    mov eax,[desk_h]
    sub eax,76
    mov [origin_y],eax
    mov eax,2
    mov ebx,3
    mov ecx,P5_SLOTS*P5_STEP+8
    mov edx,66
    mov edi,C_SHADOW
    call rounded_rect
    xor eax,eax
    xor ebx,ebx
    mov edi,C_PAPER
    call rounded_rect
    xor ebp,ebp
.slot:
    mov eax,[center_x]
    imul ecx,ebp,P5_STEP
    add eax,ecx
    add eax,28
    mov [origin_x],eax
    mov eax,[desk_h]
    sub eax,70
    mov [origin_y],eax
    movzx eax,byte [active]
    call p5_dock_slot_for_app
    cmp eax,ebp
    jne .icon
    mov eax,-14
    mov ebx,-3
    mov ecx,64
    mov edx,59
    mov edi,C_BLUE
    call rounded_rect
.icon:
    push rbp
    movzx ebp,byte [p5_order+rbp]
    cmp ebp,4
    jb .legacy
    xor eax,eax
    xor ebx,ebx
    movzx edi,byte [p5_tile_colors+rbp-4]
    mov esi,v_tile
    call vector_path
    mov esi,[p5_glyphs+rbp*4-16]
    mov edi,C_WHITE
    call vector_path
    jmp .label
.legacy:
    call draw_icon
.label:
    pop rbp
    movzx eax,byte [p5_order+rbp]
    mov esi,[p5_names+rax*4]
    call ui_text_width
    mov eax,36
    sub eax,ecx
    sar eax,1
    mov ebx,39
    mov edi,C_INK
    call draw_ui_text
    movzx eax,byte [p5_order+rbp]
    cmp eax,7
    je .next
    movzx ecx,byte [p5_slot_apps+rax]
    mov eax,ecx
    call p5_dock_slot_for_app
    cmp eax,ebp
    jne .next
    cmp byte [visible+rcx],0
    je .maybe_min
    RECT 14,54,8,2,C_ACCENT
    jmp .next
.maybe_min:
    cmp byte [minimized+rcx],0
    je .next
    RECT 12,53,12,3,C_MUTED
.next:
    inc ebp
    cmp ebp,P5_SLOTS
    jb .slot
    mov dword [origin_x],0
    mov dword [origin_y],0
    ret

p5_names dd title_files,dock_editor,title_term,dock_about,title_settings,p5_activity,p5_installer,p5_trashname
p5_order db 4,5,0,1,2,3,6,7
p5_reverse db 2,3,4,5,0
p5_trashname db 'Trash',0
p5_slot_apps db 0,1,2,3,4,3,3
p5_glyphs dd p5_sliders,p5_wave,p5_package,p5_bin
p5_tile_colors db C_MUTED,C_GREEN,C_GOLD,C_LILAC
p5_activity db 'Activity',0
p5_installer db 'Installer',0
p5_msg_full db 'P5 fullscreen',0
p5_msg_max db 'P5 workspace maximized',0
p5_msg_normal db 'P5 geometry restored',0
PATH p5_bin,36,36,6,10,14,10,14,7,22,7,22,10,30,10,30,13,6,13,6,10,9,16,27,16,25,30,11,30,9,16
PATH p5_sliders,36,36,6,9,14,9,14,6,18,6,18,9,30,9,30,12,18,12,18,15,14,15,14,12,6,12,6,20,20,20,20,17,24,17,24,20,30,20,30,23,24,23,24,26,20,26,20,23,6,23
PATH p5_wave,36,36,4,19,10,19,14,9,19,23,23,14,25,18,32,18,32,21,24,21,23,20,19,29,14,16,12,22,4,22
PATH p5_package,36,36,6,12,18,6,30,12,18,18,6,12,6,25,17,31,17,20,6,14,6,12,30,12,30,25,20,31,20,20,30,14,30,12
PATH p5_plus,12,12,5,3,7,3,7,5,9,5,9,7,7,7,7,9,5,9,5,7,3,7,3,5,5,5

; Centre-sampled 160x96 indexed surfaces are used ONLY during motion; the
; settled window is always live, independently rasterized at native scale.
; Allocate a thumbnail on demand, never a full 4K scratch framebuffer.
%define P5_TW 160
%define P5_TH 96
%define P5_TIME (1193182/4)
p5_thumbs times APP_COUNT dd 0
p5_anim_id db NONE
p5_direction db 0                  ; 1 inward, 0 outward
p5_reduced db 0
align 4
p5_phase dd 0
p5_start_phase dd 0
p5_start_time dq 0
p5_frame_time dq 0
p5_monotone dq 0
p5_frame_count dd 0

p5_clock:
    ; Latch the free-running channel 0 count between IRQs. Re-read state on
    ; the next sample if IRQ0 is pending: clamp the rare wrap to monotonic.
    pushfq
    cli
    push rcx
    push rdx
    ; Mode 3 reloads on EACH half-period and decrements by two. Latch
    ; both OUT state and count with one 8254 read-back command; using the
    ; raw count alone would double the slope and pause on each half-cycle.
    mov al,0xc2
    out 0x43,al
    in al,0x40
    mov cl,al
    in al,0x40
    mov dl,al
    in al,0x40
    mov dh,al
    movzx edx,dx
    mov eax,(1193182+TIMER_HZ/2)/TIMER_HZ
    sub eax,edx
    shr eax,1
    test cl,0x80
    jnz .high
    add eax,((1193182+TIMER_HZ/2)/TIMER_HZ+1)/2
.high:
    mov rcx,[ticks]
    imul rcx,(1193182+TIMER_HZ/2)/TIMER_HZ
    add rax,rcx
    cmp rax,[p5_monotone]
    cmovb rax,[p5_monotone]
    mov [p5_monotone],rax
    pop rdx
    pop rcx
    popfq
    ret

p5_capture:
    ; ESI app index. First repaint this app on top of the cursor-free FRAME:
    ; a click can raise an obscured window and minimize it in the same event.
    pusha
    mov r12d,esi
    mov edi,[p5_thumbs+r12*4]
    test edi,edi
    jnz .copy
    mov edi,P5_TW*P5_TH
    call kmalloc
    test eax,eax
    jz .done
    mov [p5_thumbs+r12*4],eax
.copy:
    mov esi,r12d
    call draw_window
    mov edi,[p5_thumbs+r12*4]
    mov r8d,[win_x+r12*4]
    mov r9d,[win_y+r12*4]
    mov r10d,[win_w+r12*4]
    mov r11d,[win_h+r12*4]
    mov ebx,[ui_scale]
    imul r8d,ebx
    imul r9d,ebx
    imul r10d,ebx
    imul r11d,ebx
    shr r8d,2
    shr r9d,2
    cmp r8d,[canvas_w]
    jae .done
    cmp r9d,[canvas_h]
    jae .done
    shr r10d,2
    shr r11d,2
    mov eax,[canvas_w]
    sub eax,r8d
    cmp r10d,eax
    cmova r10d,eax
    mov eax,[canvas_h]
    sub eax,r9d
    cmp r11d,eax
    cmova r11d,eax
    imul r9d,[canvas_w]
    lea r12d,[r9+r8+FRAME]
    mov eax,r10d
    shl eax,16
    xor edx,edx
    mov ecx,P5_TW
    div ecx
    mov r10d,eax
    mov eax,r11d
    shl eax,16
    xor edx,edx
    mov ecx,P5_TH
    div ecx
    mov r11d,eax
    mov r8d,r11d
    shr r8d,1
    mov ebp,P5_TH
.row:
    mov esi,r8d
    shr esi,16
    imul esi,[canvas_w]
    add esi,r12d
    mov r9d,r10d
    shr r9d,1
    mov ecx,P5_TW
.col:
    mov eax,r9d
    shr eax,16
    mov al,[rsi+rax]
    stosb
    add r9d,r10d
    dec ecx
    jnz .col
    add r8d,r11d
    dec ebp
    jnz .row
.done:
    popa
    ret

p5_minimize_start:
    pusha
    cmp byte [p5_reduced],0
    jne .skip
    cmp [p5_anim_id],sil
    je .reverse
    call p5_capture
    cmp dword [p5_thumbs+rsi*4],0
    je .skip
    mov dword [p5_phase],0
.reverse:
    mov byte [p5_direction],1
    call p5_anim_begin
    LOG p5_msg_min
.skip: popa
    ret

p5_anim_restore:
    pusha
    cmp byte [p5_reduced],0
    jne .skip
    cmp dword [p5_thumbs+rsi*4],0
    je .skip
    cmp [p5_anim_id],sil
    je .reverse
    mov dword [p5_phase],1024
.reverse:
    mov byte [p5_direction],0
    call p5_anim_begin
    LOG p5_msg_restore
.skip: popa
    ret

p5_anim_begin:
    mov [p5_anim_id],sil
    mov eax,[p5_phase]
    mov [p5_start_phase],eax
    call p5_clock
    mov [p5_start_time],rax
    mov [p5_frame_time],rax
    mov byte [p4_motion_only],0
    mov byte [redraw],1
    ret

p5_anim_poll:
    cmp byte [p5_anim_id],NONE
    je .done
    pusha
    call p5_clock
    mov rdx,rax
    sub rdx,[p5_frame_time]
    cmp rdx,1193182/60
    jb .out
    mov [p5_frame_time],rax
    sub rax,[p5_start_time]
    imul rax,1024
    xor edx,edx
    mov ecx,P5_TIME
    div rcx
    cmp byte [p5_direction],0
    jne .inward
    neg eax
.inward:
    add eax,[p5_start_phase]
    cmp eax,0
    jle .finished
    cmp eax,1024
    jge .finished
    mov [p5_phase],eax
    jmp .dirty
.finished:
    mov byte [p5_anim_id],NONE
.dirty:
    mov byte [redraw],1
    mov byte [p4_motion_only],0
.out: popa
.done: ret

; Interpolate signed endpoints EAX -> EBX by smoothstep in R14D (0..1024).
p5_interp:
    sub ebx,eax
    imul ebx,r14d
    sar ebx,10
    add eax,ebx
    imul eax,[ui_scale]
    sar eax,2
    ret

p5_anim_draw:
    movzx esi,byte [p5_anim_id]
    cmp esi,NONE
    je .done
    pusha
    mov r8d,esi
    mov r14d,[p5_phase]
    mov eax,3072
    lea ebx,[r14+r14]
    sub eax,ebx
    imul r14d,r14d
    imul r14d,eax
    shr r14d,20                    ; 3t²-2t³, exact Q10 endpoints
    mov eax,esi
    call p5_dock_slot_for_app
    imul ebx,eax,P5_STEP
    add ebx,[center_x]
    add ebx,28
    mov eax,[win_x+r8*4]
    call p5_interp
    mov r9d,eax
    mov ebx,[desk_h]
    sub ebx,70
    mov eax,[win_y+r8*4]
    call p5_interp
    mov r10d,eax
    mov eax,[win_w+r8*4]
    mov ebx,36
    call p5_interp
    mov r11d,eax
    mov eax,[win_h+r8*4]
    mov ebx,36
    call p5_interp
    mov ebp,eax
    ; Physical clipping against the actual indexed surface at fractional scales.
    mov eax,[canvas_w]
    sub eax,r9d
    jbe .out
    cmp r11d,eax
    cmova r11d,eax
    mov eax,[canvas_h]
    sub eax,r10d
    jbe .out
    cmp ebp,eax
    cmova ebp,eax
    test r11d,r11d
    jz .out
    test ebp,ebp
    jz .out
    imul r10d,[canvas_w]
    lea r15d,[r10+r9+FRAME]
    mov r13d,[p5_thumbs+r8*4]
    mov eax,P5_TW<<16
    xor edx,edx
    div r11d
    mov r8d,eax
    mov eax,P5_TH<<16
    xor edx,edx
    div ebp
    mov r9d,eax
    xor r10d,r10d
.row:
    mov esi,r10d
    shr esi,16
    imul esi,P5_TW
    add esi,r13d
    mov edi,r15d
    mov ecx,r11d
    xor edx,edx
.col:
    mov eax,edx
    shr eax,16
    mov al,[rsi+rax]
    stosb
    add edx,r8d
    dec ecx
    jnz .col
    add r15d,[canvas_w]
    add r10d,r9d
    dec ebp
    jnz .row
    inc dword [p5_frame_count]
.out: popa
.done: ret

p5_msg_min db 'P5 minimizing to Dock',0
p5_msg_restore db 'P5 restoring from Dock',0

; Scale suggestions use native pixel height (width alone is misleading for
; ultrawide), not post-scaling of the framebuffer. Manual P4 profiles retain
; their exact scale until the owner explicitly enables automatic selection.
p5_recommend_scale:
    mov edx,[screen_h]
    mov eax,4
    cmp edx,900
    jb .done
    inc eax
    cmp edx,1080
    jb .done
    inc eax
    cmp edx,1440
    jb .done
    inc eax
    cmp edx,1800
    jb .done
    inc eax
.done: ret

p5_apply_scale:
    call p5_recommend_scale
    mov [ui_scale],eax
    call layout
    call dp_save
    LOG msg_scale
    ret

p5_options_open:
    mov byte [p4_settings_page],2
    LOG p5_preferences
    ret

p5_options_draw:
    RECT 0,0,480,304,C_PAPER
    RECT 0,0,480,54,C_WHITE
    UI_TEXT 16,10,p5_preferences,C_INK
    UI_TEXT 16,30,p5_subtitle,C_MUTED
    UI_TEXT 18,74,p5_motion_title,C_INK
    UI_TEXT 18,94,p5_motion_hint,C_MUTED
    movzx esi,byte [p5_reduced]
    mov esi,[p5_binary+rsi*4]
    mov eax,350
    mov ebx,72
    mov ecx,98
    call draw_button
    RECT 16,119,448,1,C_LINE
    UI_TEXT 18,141,p5_auto_title,C_INK
    UI_TEXT 18,161,p5_auto_hint,C_MUTED
    movzx esi,byte [p5_auto]
    mov esi,[p5_binary+rsi*4]
    mov eax,350
    mov ebx,138
    mov ecx,98
    call draw_button
    UI_TEXT 18,204,p5_current_rec,C_MUTED
    call p5_recommend_scale
    mov esi,[scale_labels+rax*4-16]
    mov eax,170
    mov ebx,204
    mov edi,C_INK
    call draw_ui_text
    BUTTON 18,263,150,p4_k_back
    ret
p5_options_key:
    cmp al,'m'
    je p5_toggle_motion
    cmp al,'a'
    je p5_toggle_auto
    cmp al,27
    je settings_open
    ret
p5_options_click:
    cmp ebx,72
    jb .no
    cmp ebx,94
    jb .motion
    cmp ebx,138
    jb .no
    cmp ebx,160
    jb .auto
    cmp ebx,263
    jb .no
    cmp ebx,285
    jae .no
    cmp eax,18
    jb .no
    cmp eax,168
    jb settings_open
.no: ret
.motion:
    cmp eax,350
    jb .no
    cmp eax,448
    jb p5_toggle_motion
    ret
.auto:
    cmp eax,350
    jb .no
    cmp eax,448
    jb p5_toggle_auto
    ret
p5_toggle_motion:
    xor byte [p5_reduced],1
    mov byte [p5_anim_id],NONE
    LOG p5_motion_title
    jmp p5_pref_write
p5_toggle_auto:
    xor byte [p5_auto],1
    call p5_pref_write
    cmp byte [p5_auto],0
    je .done
    call p5_apply_scale
.done: ret

; Separate, versioned record: P4 settings and foreign files are never replaced.
p5_pref_allowed:
    cmp byte [fs_readonly],0
    jne .no
    cmp dword [fs_active],0
    je .no
%if STAGE >= 5
    cmp byte [ins_media],0
    jne .no
%endif
    clc
    ret
.no: stc
    ret
p5_pref_lookup:
    xor eax,eax
    mov esi,p5_pref_name
    jmp fs_lookup
p5_pref_read:
    push rax
    mov edi,p5_pref_tmp
    mov ecx,6
    call fs_read_large
    jc .bad
    cmp eax,6
    jne .bad
    cmp dword [p5_pref_tmp],'MDK5'
    jne .bad
    cmp byte [p5_pref_tmp+4],1
    ja .bad
    cmp byte [p5_pref_tmp+5],1
    ja .bad
    pop rax
    clc
    ret
.bad: pop rax
    stc
    ret
p5_pref_restore:
    cmp byte [p5_pref_checked],0
    jne .ret
    mov byte [p5_pref_checked],1
    pusha
    call p5_pref_allowed
    jc .out
    call p5_pref_lookup
    jc .out
    call p5_pref_read
    jc .out
    mov ax,[p5_pref_tmp+4]
    mov [p5_reduced],al
    mov [p5_auto],ah
.out: popa
.ret: ret
p5_pref_write:
    pusha
    call p5_pref_allowed
    jc .out
    mov al,[p5_reduced]
    mov [p5_pref_new+4],al
    mov al,[p5_auto]
    mov [p5_pref_new+5],al
    call p5_pref_lookup
    jc .absent
    call p5_pref_read
    jc .out
    cmp word [p5_pref_new+4],0
    jne .update
    call fs_remove
    jmp .out
.update:
    mov esi,p5_pref_new
    mov ecx,6
    call fs_write
    jmp .out
.absent:
    cmp word [p5_pref_new+4],0
    je .out
    xor eax,eax
    mov esi,p5_pref_name
    mov edi,p5_pref_new
    mov ecx,6
    call fs_save_new
.out: popa
    ret
p5_pref_name db '/.myos-desktop.p5',0
p5_pref_new db 'MDK5',0,0
p5_pref_tmp times 7 db 0
p5_pref_checked db 0
p5_auto db 0
p5_preferences db 'Desktop & Dock (D)',0
p5_rec_button db 'Use recommended scale (A)',0
p5_subtitle db 'Appearance and accessibility',0
p5_motion_title db 'Reduce motion (M)',0
p5_motion_hint db 'Skip window transitions; keep the same controls.',0
p5_auto_title db 'Adaptive scale (A)',0
p5_auto_hint db 'Suggest native sizes for the selected resolution.',0
p5_current_rec db 'Recommended here:',0
p5_binary dd p5_off,p5_on
p5_off db 'Off',0
p5_on db 'On',0

; Drag compositor. Capture the static scene below the dragged window and its
; opaque client surface. For each new position restore only the union damage
; rectangle from the background plane; reuse client pixels only when the
; native raster phase matches on BOTH axes. Edges/chrome stay vector-rendered.
; Both surfaces are optional and short-lived. OOM always uses live painting.
p5_back_ptr dd 0
p5_face_ptr dd 0
p5_face_size dd 0
p5_back_size dd 0
p5_face_w dd 0
p5_face_h dd 0
p5_old_phase dd 0
p5_back_valid db 0
p5_face_valid db 0
align 4
p5_scene_hits dd 0
p5_face_hits dd 0

p5_layer_reap:
    cmp byte [dragging],NONE
    jne .done
    cmp dword [p5_back_ptr],0
    jne .free
    cmp dword [p5_face_ptr],0
    je .done
.free:
    pusha
    mov edi,[p5_back_ptr]
    test edi,edi
    jz .face
    call kfree
.face:
    mov edi,[p5_face_ptr]
    test edi,edi
    jz .reset
    call kfree
.reset:
    mov dword [p5_back_ptr],0
    mov dword [p5_face_ptr],0
    mov byte [p5_back_valid],0
    mov byte [p5_face_valid],0
    popa
.done: ret

p5_alloc_layer:
    ; EDI byte count. Preserve a 2 MiB PMM reserve and never allocate above
    ; 16 MiB for one transient indexed plane. EAX=0 if full repaint required.
    xor eax,eax
    cmp edi,16*1024*1024
    ja .done
    lea edx,[rdi+4095]
    shr edx,12
    add edx,512
    cmp rdx,[pmm_free]
    ja .done
    jmp kmalloc
.done: ret

%macro P5_COPY 0
    ; TCG can return to its dispatcher for each REP iteration. Eight qwords
    ; per straight-line block also work on SSE-free boot checkpoints.
    cmp ecx,64
    jb %%tail
%%bulk:
    %assign idx 0
    %rep 8
        mov rax,[rsi+idx]
        mov [rdi+idx],rax
        %assign idx idx+8
    %endrep
    add esi,64
    add edi,64
    sub ecx,64
    cmp ecx,64
    jae %%bulk
%%tail:
    mov eax,ecx
    shr ecx,3
    rep movsq
    mov ecx,eax
    and ecx,7
    rep movsb
%endmacro
; TCG results for the interactive workload must determine the default:
; copying two RAM surfaces can cost more than rerasterizing simple windows.
; Keep the tested P4 damage path unless this build explicitly opts in.
%ifdef P5_EXPERIMENTAL_LAYERS
p5_layers_enabled db 1
%else
p5_layers_enabled db 0
%endif
p5_back_capture:
    cmp byte [p5_layers_enabled],0
    je .done
    cmp byte [p4_clip],0
    jne .done
    cmp byte [dragging],NONE
    je .done
    cmp byte [is_resizing],0
    jne .done
    cmp sil,[active]
    jne .done
    cmp byte [previewing],0
    jne .done
    cmp byte [p5_anim_id],NONE
    jne .done
    pusha
    mov byte [p5_back_valid],0
    mov byte [p5_face_valid],0
    mov r12d,[canvas_w]
    imul r12d,[canvas_h]
    mov edi,[p5_back_ptr]
    test edi,edi
    jnz .existing
    mov edi,r12d
    call p5_alloc_layer
    test eax,eax
    jz .out
    mov edi,eax
    mov [p5_back_ptr],eax
    mov [p5_back_size],r12d
.existing:
    cmp r12d,[p5_back_size]
    ja .out
    mov esi,FRAME
    mov ecx,r12d
    P5_COPY
    mov byte [p5_back_valid],1
.out: popa
.done: ret

p5_back_restore:
    cmp byte [p4_clip],1
    jne .no
    cmp byte [p5_back_valid],1
    jne .no
    cmp byte [p5_anim_id],NONE
    jne .no
    cmp byte [dragging],NONE
    je .no
    cmp byte [is_resizing],0
    jne .no
    pusha
    mov r8d,[canvas_w]
    mov eax,[p4_top]
    imul eax,r8d
    add eax,[p4_left]
    lea edi,[rax+FRAME]
    mov esi,[p5_back_ptr]
    add esi,eax
    mov r9d,[p4_right]
    sub r9d,[p4_left]
    jbe .out
    mov edx,[p4_bottom]
    sub edx,[p4_top]
    jbe .out
    sub r8d,r9d
.row:
    mov ecx,r9d
    P5_COPY
    add edi,r8d
    add esi,r8d
    dec edx
    jnz .row
    inc dword [p5_scene_hits]
.out: popa
    stc
    ret
.no: clc
    ret

; Compute native pixmap origin ESI (FRAME byte address), extent R10D, R11D
; and 2D quarter-pixel phase R12D for app index EBP*1 (pre-scaled by four).
p5_face_bounds:
    mov ebx,[ui_scale]
    mov eax,[win_x+rbp]
    imul eax,ebx
    mov edx,[win_y+rbp]
    add edx,28
    imul edx,ebx
    mov r12d,eax
    and r12d,3
    shl r12d,2
    mov ecx,edx
    and ecx,3
    or r12d,ecx
    mov r10d,[win_w+rbp]
    imul r10d,ebx
    add r10d,eax
    shr r10d,2
    cmp r10d,[canvas_w]
    cmova r10d,[canvas_w]
    shr eax,2
    sub r10d,eax
    jbe .bad
    mov r11d,[win_h+rbp]
    sub r11d,28
    imul r11d,ebx
    add r11d,edx
    shr r11d,2
    cmp r11d,[canvas_h]
    cmova r11d,[canvas_h]
    shr edx,2
    sub r11d,edx
    jbe .bad
    imul edx,[canvas_w]
    lea esi,[rdx+rax+FRAME]
    clc
    ret
.bad: stc
    ret
p5_face_capture:
    cmp byte [p4_clip],0
    jne .done
    cmp byte [p5_back_valid],1
    jne .done
    cmp sil,[active]
    jne .done
    pusha
    lea ebp,[rsi*4]
    call p5_face_bounds
    jc .out
    mov [p5_old_phase],r12d
    mov [p5_face_w],r10d
    mov [p5_face_h],r11d
    mov eax,r10d
    imul eax,r11d
    cmp eax,[p5_face_size]
    ja .alloc
    cmp dword [p5_face_ptr],0
    jne .copy
.alloc:
    cmp dword [p5_face_ptr],0
    jne .out
    pusha
    mov edi,eax
    mov [p5_face_size],eax
    call p5_alloc_layer
    mov [p5_face_ptr],eax
    popa
    cmp dword [p5_face_ptr],0
    je .out
.copy:
    mov edi,[p5_face_ptr]
    mov r8d,[canvas_w]
    sub r8d,r10d
.row:
    mov ecx,r10d
    P5_COPY
    add esi,r8d
    dec r11d
    jnz .row
    mov byte [p5_face_valid],1
.out: popa
.done: ret
p5_face_restore:
    cmp byte [p4_clip],1
    jne .no
    cmp byte [p5_back_valid],1
    jne .no
    cmp byte [p5_face_valid],1
    jne .no
    cmp bpl,[dragging]
    jne .no
    pusha
    call p5_face_bounds
    jc .live
    cmp r12d,[p5_old_phase]
    jne .live
    cmp r10d,[p5_face_w]
    jne .live
    cmp r11d,[p5_face_h]
    jne .live
    mov edi,esi
    mov esi,[p5_face_ptr]
    mov r8d,[canvas_w]
    sub r8d,r10d
.row:
    mov ecx,r10d
    P5_COPY
    add edi,r8d
    dec r11d
    jnz .row
    inc dword [p5_face_hits]
    popa
    stc
    ret
.live: popa
.no: clc
    ret
