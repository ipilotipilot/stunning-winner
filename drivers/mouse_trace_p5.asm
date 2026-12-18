; Optional developer image only. Events: one tag and three fixed-width
; 32-bit fields (PIT tick, A, B) in hex. No keyboard scan codes captured.
; PIC handling and desktop input run on the BSP; IF protects reservation and
; publication. If the driver is moved to multiple CPUs this must be revisited.
%if STAGE < 4
    %error "MOUSE_TRACE_P5 requires desktop support"
%endif
%ifdef MOUSE_TRACE_STRESS_P5
; Test-only knob to exercise overflow and exhaustion within one boot.
%define M5_MASK 3
%define M5_BUDGET 64
%else
%define M5_MASK 255
%define M5_BUDGET 8192
%endif
m5_aux_command:                 ; only mouse device commands, not keyboard
    cmp bl,0x20
    jne m5_return
    movzx esi,al
    xor edi,edi
    mov al,'C'
    jmp m5_put
m5_aux_reply:
    cmp bl,0x20
    jne m5_return
    movzx esi,al
    xor edi,edi
    mov al,'A'
    jmp m5_put
m5_device_id:
    movzx esi,al
    xor edi,edi
    mov al,'I'
    jmp m5_put
m5_config:
    movzx esi,byte [ps2_config]
    movzx edi,byte [ps2_present]
    shl edi,8
    mov dil,[ps2_packet_len]
    mov al,'F'
    jmp m5_put
m5_aux_wire:
    test dl,0x20
    jz m5_return
    movzx esi,al
    movzx edi,dl
    shl edi,8
    or esi,edi
    movzx edi,byte [m5_irq]
    shl edi,8
    mov dil,[ps2_packet_n]
    mov al,'R'
    jmp m5_put
m5_wire_error:
    movzx esi,dl
    movzx edi,byte [ps2_packet_n]
    mov al,'E'
    jmp m5_put
m5_expired:
    mov esi,edx                  ; elapsed PIT ticks
    mov edi,[ps2_resyncs]
    mov al,'T'
    jmp m5_put
m5_orphan:
    movzx esi,al
    xor edi,edi
    mov al,'O'
    jmp m5_put
m5_packet:
    mov esi,[ps2_packet]
    movzx edi,byte [ps2_packet_len]
    cmp edi,4
    je .raw
    and esi,0x00ffffff
.raw:
    mov al,'P'
    jmp m5_put
m5_full:
    mov esi,[mouse_head]
    mov edi,[mouse_tail]
    mov al,'!'
    jmp m5_put
m5_queued:
    mov esi,[mouse_head]
    mov edi,[mouse_tail]
    mov al,'Q'
    jmp m5_put
m5_dequeued:
    mov dword [m5_dx],0x80000000 ; per-axis overflow means no delta applied
    mov dword [m5_dy],0x80000000
    mov esi,[mouse_head]
    mov edi,[mouse_tail]
    mov al,'U'
    jmp m5_put
m5_delivered:
    mov esi,[m5_dx]
    mov edi,[m5_dy]
    mov al,'D'
    call m5_put
    mov esi,[pointer_x]
    mov edi,[pointer_y]
    mov al,'V'
    call m5_put
    mov esi,[mouse_x]
    mov edi,[mouse_y]
    mov al,'G'
    jmp m5_put
m5_scanout:                      ; coordinates last drawn, not a readback
    cmp byte [cursor_moved],0
    je m5_return
    mov esi,[old_x]
    mov edi,[old_y]
    mov al,'S'
    jmp m5_put
m5_return:
    ret

; IF never disabled for string formatting, filesystem calls or serial I/O.
; Full trace ring drops *trace* only. Stop admitting events at the per-boot
; budget even on a noisy link, without impacting the ordinary input queues.
m5_put:
    pushfq
    cli
    cmp dword [m5_seen],M5_BUDGET
    jae .done
    inc dword [m5_seen]
    mov ecx,[m5_w]
    lea edx,[rcx+1]
    and edx,M5_MASK
    cmp edx,[m5_r]
    je .drop
    shl ecx,4
    movzx eax,al
    mov [m5_ring+rcx],eax
    mov eax,[ticks]
    mov [m5_ring+rcx+4],eax
    mov [m5_ring+rcx+8],esi
    mov [m5_ring+rcx+12],edi
    mov [m5_w],edx
    jmp .done
.drop:
    inc dword [m5_lost]
.done:
    popfq
    ret

; At most eight stored records per desktop turn. The IRQ producer never
; blocks. UART output uses the existing bounded transmitter on the desktop.
m5_drain:
    pusha
    mov ebp,8
.again:
    mov ebx,[m5_r]
    cmp ebx,[m5_w]
    je .stats
    mov esi,ebx
    shl esi,4
    add esi,m5_ring
    mov al,[rsi]
    mov ecx,[rsi+4]
    mov edx,[rsi+8]
    mov r8d,[rsi+12]             ; finish copying before releasing reader slot
    inc ebx
    and ebx,M5_MASK
    mov [m5_r],ebx
    call m5_line
    dec ebp
    jnz .again
    jmp .done
.stats:
    mov edx,[m5_lost]
    cmp edx,[m5_reported]
    je .limit
    mov [m5_reported],edx
    mov al,'L'
    mov ecx,[ticks]
    mov r8d,[input_drops]
    call m5_line
.limit:
    cmp dword [m5_seen],M5_BUDGET
    jb .done
    cmp byte [m5_stopped],0
    jne .done
    inc byte [m5_stopped]
    mov al,'Z'
    mov ecx,[ticks]
    mov edx,M5_BUDGET
    mov r8d,[m5_lost]
    call m5_line
.done:
    popa
    ret
m5_line:
    mov [m5_buf+3],al
    mov edi,m5_buf+5
    mov eax,ecx
    call .hex
    inc edi
    mov eax,edx
    call .hex
    inc edi
    mov eax,r8d
    call .hex
    mov esi,m5_buf
    jmp serial_log
.hex:
    mov ecx,8
.digit:
    rol eax,4
    movzx ebx,al
    and bl,15
    mov bl,[m5_alphabet+rbx]     ; RBX zero-extended before each hex word
    mov [rdi],bl
    inc edi
    loop .digit
    ret
m5_alphabet db '0123456789ABCDEF'
m5_buf db 'M5 ? 00000000 00000000 00000000',0
m5_irq db 0
m5_stopped db 0
section .bss
alignb 4
m5_ring resd (M5_MASK+1)*4
m5_r resd 1
m5_w resd 1
m5_seen resd 1
m5_lost resd 1
m5_reported resd 1
m5_dx resd 1
m5_dy resd 1
section .text
