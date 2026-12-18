; Точка входа ядра. Загрузчик уже настроил сегменты и стек.
    call clear_screen
    mov si, welcome
    call print_string

shell:
    mov si, prompt
    call print_string
    call read_line
    mov si, line

    ; Разделяем команду и аргументы по первому пробелу.
.skip_spaces:
    cmp byte [si], ' '
    jne .word
    inc si
    jmp .skip_spaces
.word:
    cmp byte [si], 0
    je shell
    mov bx, si
.scan:
    cmp byte [bx], 0
    je .dispatch
    cmp byte [bx], ' '
    je .split
    inc bx
    jmp .scan
.split:
    mov byte [bx], 0
    inc bx                     ; BX указывает на текст после команды.
.dispatch:
    mov di, cmd_help
    call strings_equal
    je .help
    mov di, cmd_echo
    call strings_equal
    je .echo
    mov di, cmd_clear
    call strings_equal
    je .clear
    mov si, unknown_command
    call print_string
    jmp shell
.help:
    mov si, help_text
    call print_string
    jmp shell
.echo:
    mov si, bx
    call print_string
    mov si, newline
    call print_string
    jmp shell
.clear:
    call clear_screen
    jmp shell

; SI и DI указывают на строки. При равенстве ZF = 1.
strings_equal:
    push si
.next:
    lodsb
    cmp al, [di]
    jne .done
    inc di
    test al, al
    jnz .next
.done:
    pop si
    ret

; Читаем строку до Enter, оставляя место для завершающего нуля.
read_line:
    mov di, line
.key:
    xor ah, ah
    int 0x16
    cmp al, 13
    je .enter
    cmp al, 8
    je .backspace
    cmp al, 32
    jb .key
    cmp al, 126
    ja .key
    cmp di, line_end - 1
    jae .key
    stosb
    call print_char
    jmp .key
.backspace:
    cmp di, line
    je .key
    dec di
    mov si, erase_char
    call print_string
    jmp .key
.enter:
    mov byte [di], 0
    mov si, newline
    jmp print_string

clear_screen:
    mov ax, 0x0003             ; Текстовый режим VGA, 80 на 25 символов.
    int 0x10
    ret

print_string:
    lodsb
    test al, al
    jz .done
    call print_char
    jmp print_string
.done:
    ret

print_char:
    push bx
    mov ah, 0x0E
    mov bx, 7
    int 0x10
    pop bx
    ret

welcome         db 'MyOS ready. Type help.', 13, 10, 0
prompt          db 'os> ', 0
cmd_help        db 'help', 0
cmd_echo        db 'echo', 0
cmd_clear       db 'clear', 0
help_text       db 'help       List commands', 13, 10
                db 'echo TEXT  Print TEXT', 13, 10
                db 'clear      Clear the screen', 13, 10, 0
unknown_command db 'Unknown command. Type help.', 13, 10, 0
erase_char      db 8, ' ', 8, 0
newline         db 13, 10, 0
line            times 64 db 0
line_end:
