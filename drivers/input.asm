bits 64
; i8042. Translated keyboard set 1; negotiate 3/4-byte mouse packet framing.
; The PIC handler saves the interrupted context, calls input_irq with IF=0
; for both IRQ1 and IRQ12, then acknowledges the PIC. No GUI calls in IRQs.
%define PS2_TIMEOUT 16384
%define PS2_MASK 255
%define P4_INPUT_PREFS 1
; A normal PS/2 packet is contiguous at the wire clock. 250 ms tolerates
; IRQ latency; expires only a partial packet, never suppresses fresh input.
%define PS2_GAP_TICKS ((TIMER_HZ + 3) / 4)
%define KEV_LAYOUT 0x20000

; Release image: no trace hooks, ring, or mouse telemetry compiled in.
%macro M5 1
%ifdef MOUSE_TRACE_P5
    pushfq
    pusha
    call m5_%1
    popa
    popfq
%endif
%endmacro

; Wait for IBF to clear. CF reports timeouts and absent controller.
ps2_write_ready:
    push rax
    mov ecx, PS2_TIMEOUT
.wait:
    in al, 0x64
    cmp al, 0xff
    je .failed
    test al, 2
    jz .ready
    pause
    loop .wait
.failed:
    pop rax
    stc
    ret
.ready:
    pop rax
    clc
    ret

ps2_command:
    call ps2_write_ready
    jc .done
    out 0x64, al
.done:
    ret

ps2_data:
    call ps2_write_ready
    jc .done
    out 0x60, al
.done:
    ret

; BL = expected port (0 or 20h). Reject wrong-port and damaged bytes.
ps2_read:
    mov ecx, PS2_TIMEOUT
.wait:
    in al, 0x64
    cmp al, 0xff
    je .failed
    test al, 1
    jz .again
    mov dl, al
    in al, 0x60
    and dl, 0xe0
    cmp dl, bl
%ifdef MOUSE_TRACE_P5
    jne .again
    M5 aux_reply
    jmp .done
%else
    je .done
%endif
.again:
    pause
    loop .wait
.failed:
    stc
.done:
    ret

; Controller response byte (port test, read configuration).
ps2_query:
    call ps2_command
    jc .done
    xor ebx, ebx
    call ps2_read
.done:
    ret

ps2_apply_config:
    mov al, 0x60
    call ps2_command
    jc .done
    mov al, [ps2_config]
    call ps2_data
.done:
    ret

; AL = device command, BL = 0 for keyboard or 20h for mouse.
; Retry twice on explicit RESEND. Only FAh confirms acceptance.
ps2_send:
    M5 aux_command
    mov bh, al
    mov edi, 3
.retry:
    test bl, bl
    jz .write
    mov al, 0xd4
    call ps2_command
    jc .failed
.write:
    mov al, bh
    call ps2_data
    jc .failed
    call ps2_read
    jc .failed
    cmp al, 0xfa
    je .done
    cmp al, 0xfe
    jne .failed
    dec edi
    jnz .retry
.failed:
    stc
.done:
    ret

input_init:
%if STAGE >= 4
    call input_load_prefs           ; desktop context, NOT in an IRQ
%endif
    pushfq
    cli
    pusha
    mov al, 0xad
    call ps2_command
    jc .none
    mov al, 0xa7
    call ps2_command
    jc .none
    mov ecx, 64
.drain:
    in al, 0x64
    test al, 1
    jz .configure
    in al, 0x60
    loop .drain
    jmp .none
.configure:
    mov al, 0x20
    call ps2_query
    jc .none
    and al, 0x0c
    or al, 0x70              ; translation, ports disabled, IRQs masked
    mov [ps2_config], al
    call ps2_apply_config
    jc .none
    mov al, 0xab             ; keyboard port test
    call ps2_query
    jc .mouse
    test al, al
    jnz .mouse
    mov al, 0xae
    call ps2_command
    jc .mouse
    mov al, 0xf5             ; disable scanning during setup
    call ps2_send
    jc .mouse
    mov al, 0xf0
    call ps2_send
    jc .mouse
    mov al, 2                ; set 2 on wire, set 1 after i8042 translation
    call ps2_send
    jc .mouse
    mov al, 0xf4
    call ps2_send
    jc .mouse
    and byte [ps2_config], 0xef
    or byte [ps2_config], 1
.mouse:
    mov al, 0xa9             ; auxiliary port test
    call ps2_query
    jc .finish
    test al, al
    jnz .finish
    mov al, 0xa8
    call ps2_command
    jc .finish
    mov bl, 0x20
    mov al, 0xf6             ; defaults: reporting off, stream mode, 1:1
    call ps2_send
    jc .finish
    ; Defaults do not guarantee ID 00h: firmware may have selected an
    ; extended wheel protocol. Never treat its fourth byte as a new header.
    mov al, 0xf2
    call ps2_send
    jc .finish
    call ps2_read
    jc .finish
    M5 device_id
    mov cl, 3
    test al, al
    jz .mouse_framed
    mov cl, 4
    cmp al, 3
    je .mouse_framed
    cmp al, 4
    jne .finish              ; unsupported protocol: no ambiguous framing
.mouse_framed:
    mov [ps2_packet_len], cl
    mov byte [ps2_packet_n], 0
    mov al, 0xf4
    call ps2_send
    jc .finish
    and byte [ps2_config], 0xdf
    or byte [ps2_config], 2
.finish:
    call ps2_apply_config
    jc .none
    mov al, [ps2_config]
    and al, 3
    mov [ps2_present], al
    cmp al, 3
    je .both
    test al, al
    jz .none
    test al, 1
    jz .mouse_only
    LOG msg_no_mouse
    jmp .return
.mouse_only:
    LOG msg_no_key
    jmp .return
.both:
    LOG msg_input_ready
    jmp .return
.none:
    LOG msg_no_input
.return:
    M5 config
    popa
    popfq
    ret

; One producer on the bootstrap CPU. Publish only complete events.
; The bounded drain handles back-to-back bytes on either IRQ.
input_irq:
%ifdef MOUSE_TRACE_P5
    mov [m5_irq],al          ; PIC vector 21h or 2ch at dispatch
%endif
    mov r10d, 16
.next:
    in al, 0x64
    cmp al, 0xff
    je .done
    test al, 1
    jz .done
    mov dl, al
    in al, 0x60
    M5 aux_wire
    test dl, 0xc0
    jnz .bad
    test dl, 0x20
    jnz .mouse
    call ps2_scancode
    jmp .again
.mouse:
    call ps2_mouse_byte
    jmp .again
.bad:
    ; The status error belongs to the port identified by this status byte.
    ; An AUX error cannot invalidate an E0 keyboard prefix, or vice versa.
    test dl, 0x20
    jz .bad_key
    M5 wire_error
    mov byte [ps2_packet_n], 0
    jmp .dropped
.bad_key:
    mov byte [ps2_extended], 0
    mov byte [ps2_pause], 0
.dropped:
    inc dword [input_drops]
.again:
    dec r10d
    jnz .next
.done:
    ret

ps2_mouse_byte:
    movzx esi, byte [ps2_packet_n]
    mov ecx, [ticks]
    test esi, esi
    jz .start
    mov edx, ecx
    sub edx, [ps2_mouse_tick]      ; unsigned elapsed; valid across wraparound
    cmp edx, PS2_GAP_TICKS
    jb .store
    ; A stale header/X from a truncated packet must not consume the next
    ; complete packet's header as a displacement. Re-evaluate this byte.
    xor esi, esi
    mov byte [ps2_packet_n], 0
    inc dword [ps2_resyncs]
    M5 expired
.start:
    test al, 8                ; first byte has the sync bit set
%ifdef MOUSE_TRACE_P5
    jnz .store
    M5 orphan
    ret
%else
    jz .done
%endif
.store:
    mov [ps2_mouse_tick], ecx
    mov [ps2_packet+rsi], al
    inc esi
    mov [ps2_packet_n], sil
    cmp sil, [ps2_packet_len]
    jb .done
    M5 packet
    mov byte [ps2_packet_n], 0
    mov ebx, [mouse_tail]
    lea ecx, [rbx+1]
    and ecx, PS2_MASK
    cmp ecx, [mouse_head]
%ifdef MOUSE_TRACE_P5
    jne .space
    M5 full
    jmp ps2_overrun
.space:
%else
    je ps2_overrun
%endif
    mov al, [ps2_mod]
    mov [ps2_packet+3], al     ; wheel byte, if any, is consumed; GUI uses X/Y
    mov eax, [ps2_packet]
    mov [mouse_queue+rbx*4], eax
    mov [mouse_tail], ecx
    M5 queued
.done:
    ret

ps2_overrun:
    inc dword [input_drops]
    ret

; Keep make/break state even when a queue is full. Snapshot modifiers
; in the same slot as each key, so Shift release during redraw is harmless.
ps2_scancode:
    cmp byte [ps2_pause], 0
    je .prefix
    dec byte [ps2_pause]
    ret
.prefix:
    cmp al, 0xe1
    jne .extended
    mov byte [ps2_pause], 5
    ret
.extended:
    cmp al, 0xe0
    jne .decode
    mov byte [ps2_extended], 1
    ret
.decode:
    movzx esi, byte [ps2_extended]
    mov byte [ps2_extended], 0
    mov dl, al
    and eax, 0x7f
%if STAGE >= 4
    test esi, esi
    jz .space
    cmp al, 0x5b
    je .left_win
    cmp al, 0x5c
    je .right_win
    jmp .not_space
.left_win:
    mov bl,1
    jmp .win
.right_win:
    mov bl,2
.win:
    test dl,0x80
    jnz .win_up
    or [ps2_win],bl
    ret
.win_up:
    not bl
    and [ps2_win],bl
    ret
.space:
    cmp al,0x39
    jne .not_space
    test dl,0x80
    jnz .space_up
    cmp byte [ps2_space_used],0
    jne .done                      ; suppress typematic and trailing spaces
    cmp byte [ps2_win],0
    je .not_space
    test byte [input_shortcuts],1
    jz .not_space
    mov byte [ps2_space_used],1
    jmp .layout_event
.space_up:
    mov byte [ps2_space_used],0
    ret
.not_space:
%endif
    cmp al, 0x1d
    je .ctrl
    cmp al, 0x38
    je .alt
    test esi, esi
    jnz .ordinary
    mov bl, 1
    cmp al, 0x36
    je .toggle
    mov bl, 2
    cmp al, 0x2a
    je .toggle
    cmp al, 0x3a
    jne .ordinary
    test dl, 0x80
    jnz .caps_up
    test byte [ps2_mod], 128
    jnz .done
    or byte [ps2_mod], 128
    xor byte [ps2_mod], 64
    ret
.caps_up:
    and byte [ps2_mod], 0x7f
    ret
.ctrl:
    mov bl, 4
    jmp .side
.alt:
    mov bl, 8
.side:
    test esi, esi
    jz .toggle
    shl bl, 2
.toggle:
    test dl, 0x80
    jnz .release
    or [ps2_mod], bl
    jmp .chord
.release:
    not bl
    and [ps2_mod], bl
.chord:
%if STAGE >= 4
    ; Fires once per overlap; works in either make order and on either
    ; side. A Ctrl+Alt+G host chord is not an alternate layout request.
    mov cl,[ps2_mod]
    test cl,3
    jz .not_chord
    test cl,0x28
    jz .not_chord
    cmp byte [ps2_alt_shift],0
    jne .done
    mov byte [ps2_alt_shift],1
    test cl,0x14
    jnz .done
    test byte [input_shortcuts],2
    jz .done
.layout_event:
    mov eax,KEV_LAYOUT
    jmp .enqueue
.not_chord:
    mov byte [ps2_alt_shift],0
%endif
    ret
.ordinary:
    test dl, 0x80
    jnz .done
    test al, al
    jz .done
    cmp al, 0x58
    ja .done
    shl esi, 16
    or eax, esi
    mov ah, [ps2_mod]
.enqueue:
    mov ebx, [key_tail]
    lea ecx, [rbx+1]
    and ecx, PS2_MASK
    cmp ecx, [key_head]
    je ps2_overrun
    mov [key_queue+rbx*4], eax
    mov [key_tail], ecx
.done:
    ret

; Called by the idle path with IF clear. ZF=1 iff both queues are empty.
input_pending:
    mov eax, [key_head]
    cmp eax, [key_tail]
    jne .done
    mov eax, [mouse_head]
    cmp eax, [mouse_tail]
.done:
    ret

; EAX -> [0..ECX].
clamp:
    test eax, eax
    jns .upper
    xor eax, eax
.upper:
    cmp eax, ecx
    cmova eax, ecx
    ret

; Translate the internal Ctrl/Alt left/right flags to the ABI bits.
ps2_modifiers:
    mov cl, dl
    and dl, 0x4f
    shr cl, 2
    and cl, 12
    or dl, cl
    mov [key_mod], dl
    ret

%if STAGE >= 4
; EAX raw signed delta, RDI independent axis remainder. Gain is in half
; units. Signed division toward zero preserves slow, alternating motion.
; Keep EDX (the status byte) intact; default 100% is the fast identity path.
input_scaled_delta:
    cmp byte [input_pointer_gain],2
    je .end
    push rdx
    movzx ecx,byte [input_pointer_gain]
    imul eax,ecx
    add eax,[rdi]
    cdq
    mov ecx,2
    idiv ecx
    mov [rdi],edx
    pop rdx
.end:
    ret

; Read one packet as a dword before advancing head. Coalesce movement
; until a button changes, preserving click and drag ordering.
poll_mouse:
    mov ebx, [mouse_head]
    cmp ebx, [mouse_tail]
    je .done
    mov esi, [mouse_queue+rbx*4]
    inc ebx
    and ebx, PS2_MASK
    mov [mouse_head], ebx
    M5 dequeued
    mov edx, esi
    shr edx, 24
    call ps2_modifiers
    mov edx, esi
    ; Overflow belongs to one counter. Keep an unaffected axis, and
    ; preserve button transitions even when both displacements are invalid.
    mov byte [cursor_moved], 1
    shr esi, 8
    test dl, 0x40
    jnz .next_axis
    movzx eax, sil
    test dl, 0x10
    jz .x
    sub eax, 256
.x:
%ifdef MOUSE_TRACE_P5
    mov [m5_dx],eax
%endif
    lea rdi,[input_xremain]
    call input_scaled_delta
    add eax, [pointer_x]
    mov ecx, [canvas_w]
    dec ecx
    call clamp
    mov [pointer_x], eax
    call logical_pointer
    mov ecx,[desk_w]
    dec ecx
    cmp eax,ecx
    cmova eax,ecx
    mov [mouse_x], eax
.next_axis:
    shr esi, 8
    test dl, 0x80
    jnz .buttons
    movzx eax, sil
    test dl, 0x20
    jz .y
    sub eax, 256
.y:
    neg eax
%ifdef MOUSE_TRACE_P5
    mov [m5_dy],eax
%endif
    lea rdi,[input_yremain]
    call input_scaled_delta
    add eax, [pointer_y]
    mov ecx, [canvas_h]
    dec ecx
    call clamp
    mov [pointer_y], eax
    call logical_pointer
    mov ecx,[desk_h]
    dec ecx
    cmp eax,ecx
    cmova eax,ecx
    mov [mouse_y], eax
.buttons:
    M5 delivered
    and dl, 3
    cmp dl, [mouse_down]
    je .motion
    mov [mouse_down], dl
    test dl, dl
    jz .release
    mov byte [redraw], 1
    cmp dl, 2
    je handle_context
    jmp handle_click
.release:
    mov byte [dragging], NONE
    ret
.motion:
    cmp byte [dragging], NONE
    je poll_mouse
    call drag_window
    jmp poll_mouse
.done:
    ret

poll_key:
    mov ebx, [key_head]
    cmp ebx, [key_tail]
    je .done
    mov eax, [key_queue+rbx*4]
    inc ebx
    and ebx, PS2_MASK
    mov [key_head], ebx
    test eax, KEV_LAYOUT
    jnz toggle_language            ; ordered with ordinary queued keys
    mov dl, ah
    call ps2_modifiers
    movzx ebx, al
    test eax, 0x10000
    jnz .extended
    cmp bl, 0x41
    je toggle_language
    cmp bl, 0x57
    jb .classic
    add bl, 0x2e                ; F11/F12 -> 85h/86h
.classic:
    xor eax, eax
    cmp bl, 0x3b
    jae .dispatch
    mov al, [ps2_normal+rbx]
    test dl, 4
    jnz .control
    test dl, 8
    jnz .dispatch
    test dl, 3
    jz .case
    xor dl, 64                  ; letter uppercase = Shift xor CapsLock
.case:
    cmp byte [russian], 0
    je .latin
    mov cl, [ru_keys+rbx]
    test cl, cl
    jz .latin
    mov al, cl
    test dl, 64
    jnz .dispatch
    cmp al, 0xf0
    je .yo
    add al, 32
    cmp al, 0xb0
    jb .dispatch
    add al, 48
    jmp .dispatch
.yo:
    inc al
    jmp .dispatch
.latin:
    cmp al, 'a'
    jb .symbol
    cmp al, 'z'
    ja .symbol
    test dl, 64
    jz .dispatch
    sub al, 32
    jmp .dispatch
.symbol:
    test dl, 3
    jz .dispatch
    mov al, [ps2_shifted+rbx]
    jmp .dispatch
.control:
    cmp al, 'a'
    jb .dispatch
    cmp al, 'z'
    ja .dispatch
    and al, 31
    jmp .dispatch
.extended:
    xor eax, eax
    cmp bl, 0x1c
    jne .slash
    mov al, 13
    jmp .dispatch
.slash:
    cmp bl, 0x35
    jne .nav
    mov al, '/'
    jmp .dispatch
.nav:
    cmp bl, 0x47
    jb .done
    cmp bl, 0x53
    ja .done
.dispatch:
    mov ah, bl
    mov byte [redraw], 1
    jmp handle_key
.done:
    ret

toggle_language:
    xor byte [russian], 1
    mov byte [redraw], 1
    jmp input_save_prefs

; 3=both, 1=Win+Space only, 2=Alt+Shift only. F7 always works.
input_cycle_shortcuts:
    inc byte [input_shortcuts]
    cmp byte [input_shortcuts],4
    jb .redraw
    mov byte [input_shortcuts],1
.redraw:
    mov byte [redraw],1
    jmp input_save_prefs

; Cycle 50 / 100 / 150 percent; never inherit fractions from an old gain.
input_cycle_pointer:
    inc byte [input_pointer_gain]
    cmp byte [input_pointer_gain],4
    jb .apply
    mov byte [input_pointer_gain],1
.apply:
    mov dword [input_xremain],0
    mov dword [input_yremain],0
    mov byte [redraw],1
    jmp input_save_prefs

%include "drivers/input_prefs_p4.asm"

; Tables indexed by set-1 scan code, including dummy slots for modifiers.
ps2_normal:
    db 0,27,'1234567890-=',8,9
    db 'qwertyuiop[]',13,0,'asdfghjkl;',39,96,0,92
    db 'zxcvbnm,./',0,'*',0,32,0
ps2_shifted:
    db 0,27,'!@#$%^&*()_+',8,9
    db 'QWERTYUIOP{}',13,0,'ASDFGHJKL:',34,126,0,'|'
    db 'ZXCVBNM<>?',0,'*',0,32,0
ru_keys:
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 137,150,147,138,133,141,131,152,153,135,149,154,0,0
    db 148,155,130,128,143,144,142,139,132,134,157,240,0,0
    db 159,151,145,140,136,146,156,129,158,0,0,0,0,0,0
%if ($-ru_keys) != 0x3b || (ru_keys-ps2_shifted) != 0x3b || (ps2_shifted-ps2_normal) != 0x3b
    %error "PS/2 keymap must cover 00h through 3Ah"
%endif
%else
; The driver-only checkpoint exposes exact queued packets in COM1.
poll_key:
    mov ebx, [key_head]
    cmp ebx, [key_tail]
    je .done
    mov eax, [key_queue+rbx*4]
    inc ebx
    and ebx, PS2_MASK
    mov [key_head], ebx
    mov esi, msg_key_scan
    jmp log_hex
.done:
    ret
poll_mouse:
    mov ebx, [mouse_head]
    cmp ebx, [mouse_tail]
    je .done
    mov eax, [mouse_queue+rbx*4]
    inc ebx
    and ebx, PS2_MASK
    mov [mouse_head], ebx
    mov esi, msg_mouse_packet
    jmp log_hex
.done:
    ret
msg_key_scan db 'PS/2 key=',0
msg_mouse_packet db 'PS/2 mouse=',0
%endif

russian db 0
input_shortcuts db 3
input_pointer_gain db 2
input_xremain dd 0
input_yremain dd 0
ps2_win db 0
ps2_alt_shift db 0
ps2_space_used db 0
ps2_mouse_tick dd 0
ps2_resyncs dd 0
key_mod db 0
mouse_x dd 320
mouse_y dd 240
pointer_x dd 320
pointer_y dd 240
mouse_down db 0
cursor_moved db 0
ps2_packet_n db 0
ps2_packet_len db 3
ps2_packet dd 0
ps2_config db 0
ps2_present db 0
ps2_extended db 0
ps2_pause db 0
ps2_mod db 0
input_drops dd 0
key_head dd 0
key_tail dd 0
mouse_head dd 0
mouse_tail dd 0
msg_input_ready db 'PS/2 ready',0
msg_no_mouse db 'PS/2 keyboard only',0
msg_no_key db 'PS/2 mouse only',0
msg_no_input db 'PS/2 unavailable',0
section .bss
alignb 4
key_queue resd PS2_MASK+1
mouse_queue resd PS2_MASK+1
section .text

%ifdef MOUSE_TRACE_P5
%include "drivers/mouse_trace_p5.asm"
%endif
