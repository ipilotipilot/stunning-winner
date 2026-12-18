; IRQ0 increments ticks, main loop formats time and samples the RTC.
ticks dq 0
seconds dd 0
last_time dd -1
sys_uptime db 'Uptime: '
uptime_value times 32 db 0
seconds_unit db ' s',0
clock_text db '--:--',0
sys_date db '----' ,'-','--','-','--',0
timer_init:
    mov al,0x36
    out 0x43,al
    mov ax,(1193182+TIMER_HZ/2)/TIMER_HZ
    out 0x40,al
    mov al,ah
    out 0x40,al
    jmp update_clock
read_ticks:
    mov rax,[ticks]
    ret
timer_poll:
    pusha
    call read_ticks
    xor edx,edx
    mov ecx,TIMER_HZ
    div rcx
    cmp [seconds],eax
    je .done
    mov [seconds],eax
%if STAGE >= 4
    cmp byte [visible+APP_ABOUT],0
    je .refresh
    mov byte [redraw],1
.refresh:
%endif
    call update_clock
.done:
    popa
    ret
rtc_byte:
    out 0x70,al
    in al,0x71
    ret
rtc_number:
    call rtc_byte
    test bl,4
    jnz .binary
    mov ah,al
    and al,15
    shr ah,4
    movzx edx,ah
    imul edx,10
    add al,dl
.binary:
    movzx eax,al
    ret
two_digits:
    xor edx,edx
    mov ecx,10
    div ecx
    add al,'0'
    stosb
    mov al,dl
    add al,'0'
    stosb
    ret
update_clock:
    mov eax,[seconds]
    mov edi,uptime_value
    call decimal
    mov esi,seconds_unit
    call append_string
    mov ecx,8192
.wait:
    mov al,10
    call rtc_byte
    test al,128
    jz .ready
    loop .wait
    ret
.ready:
    mov al,11
    call rtc_byte
    mov bl,al
    test bl,2
    jz .done
    mov al,2
    call rtc_number
    mov ebp,eax
    mov al,4
    call rtc_number
    cmp eax,23
    ja .done
    imul ecx,eax,60
    add ecx,ebp
    cmp [last_time],ecx
    je .done
    mov [last_time],ecx
    mov byte [redraw],1
    mov edi,clock_text
    call two_digits
    inc edi
    mov eax,ebp
    call two_digits
    mov edi,sys_date
    mov al,0x32
    call rtc_number
    test al,al
    jnz .century
    mov eax,20
.century:
    call two_digits
    mov al,9
    call rtc_number
    call two_digits
    inc edi
    mov al,8
    call rtc_number
    call two_digits
    inc edi
    mov al,7
    call rtc_number
    call two_digits
.done:
    ret
