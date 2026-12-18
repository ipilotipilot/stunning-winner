; На диске и в памяти строки UTF-8. Один байт CP866 используется только
; как индекс глифа и как результат события клавиатуры.
key_utf8:
    movzx eax,al
    cmp al, 128
    jb .done
    cmp al, 0xF0
    je .upper_yo
    cmp al, 0xF1
    je .lower_yo
    cmp al, 0xE0
    jae .lower
    add al, 16
    mov ah, al
    mov al, 0xD0
    ret
.lower:
    sub al, 0x60
    mov ah, al
    mov al, 0xD1
.done:
    ret
.upper_yo:
    mov eax, 0x81D0
    ret
.lower_yo:
    mov eax, 0x91D1
    ret

; DS:SI -> DL, SI за кодовой точкой. Незнакомая буква занимает одну ячейку.
utf8_next:
    mov dl, [esi]
    inc esi
    cmp dl, 128
    jb .done
    cmp dl, 0xD0
    je .first
    cmp dl, 0xD1
    je .second
.unknown:
    mov dl, '?'
.skip:
    cmp byte [esi], 0x80
    jb .done
    cmp byte [esi], 0xC0
    jae .done
    inc esi
    jmp .skip
.first:
    mov dl, [esi]
    cmp dl, 0x81
    je .yo
    cmp dl, 0x90
    jb .unknown
    cmp dl, 0xBF
    ja .unknown
    sub dl, 16
    inc esi
    ret
.second:
    mov dl, [esi]
    cmp dl, 0x91
    je .small_yo
    cmp dl, 0x80
    jb .unknown
    cmp dl, 0x8F
    ja .unknown
    add dl, 0x60
    inc esi
.done:
    ret
.yo:
    mov dl, 0xF0
    inc esi
    ret
.small_yo:
    mov dl, 0xF1
    inc esi
    ret

; Вызывающий проверяет, что SI находится за началом строки.
utf8_prev:
    dec esi
    cmp byte [esi], 0x80
    jb .done
    cmp byte [esi], 0xC0
    jb utf8_prev
.done:
    ret

utf8_len:
    push rsi
    push rdx
    xor ecx, ecx
.next:
    call utf8_next
    test dl, dl
    jz .done
    inc ecx
    jmp .next
.done:
    pop rdx
    pop rsi
    ret
