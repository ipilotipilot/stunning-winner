; Command links are low-address DD pointers to descriptors. Each descriptor
; contains an AMD64 function pointer (DQ) and the validated argument bounds.
%define OP_HANDLER 0
%define OP_MIN     8
%define OP_MAX     9
%define OP_GROUP   10
%define OP_CAP     11
%define OP_SYNTAX  12
%define NAME       5
%define STDOUT     1
%define STDIN      2
%define DISK       4
%define GUI        8
%define CLIP       16
%define CLOCK      32

; Вход ESI — строка команды, EDI — искомый текст. CF=0 при совпадении.
term_contains:
    pusha
.search:
    push rsi
    push rdi
.check:
    cmp byte [rdi], 0
    je .match
    cmpsb
    je .check
    pop rdi
    pop rsi
    lodsb
    test al, al
    jnz .search
    stc
    popa
    ret
.match:
    pop rdi
    pop rsi
    clc
    popa
    ret

term_strlen:
    push rsi
    xor ecx, ecx
.next:
    lodsb
    test al, al
    jz .done
    inc ecx
    jmp .next
.done:
    pop rsi
    ret

; Сравнение ASCII без учёта регистра. Файловые пути сюда не передаются.
term_fold:
    cmp al, 'A'
    jb .end
    cmp al, 'Z'
    ja .end
    add al, 32
.end:
    ret

term_equal:
    xor ecx, ecx
    jmp term_compare
term_prefix:
    mov ecx, 1
term_compare:
    push rsi
    push rdi
    push rax
.next:
    lodsb
    test al, al
    jnz .letter
    test ecx, ecx
    jnz .yes
    cmp byte [rdi], 0
    jmp .done
.letter:
    call term_fold
    mov ah, al
    mov al, [rdi]
    inc edi
    call term_fold
    cmp ah, al
    je .next
    jmp .done
.yes:
    xor eax, eax
.done:
    pop rax
    pop rdi
    pop rsi
    ret

term_next:
    add ebx, NAME
.loop:
    inc ebx
    cmp byte [rbx-1], 0
    jne .loop
    ret

; Найти ESI в реестре. EBX = запись команды или CF=1.
term_find:
    mov ebx, term_commands
.next:
    cmp dword [rbx], 0
    je .miss
    lea edi, [rbx+NAME]
    call term_equal
    je .found
    call term_next
    jmp .next
.miss:
    stc
    ret
.found:
    clc
    ret

term_complete:
    mov esi, term_line
    call term_skip_spaces
    cmp byte [rsi], 0
    je .done
    mov ebx, term_commands
    xor ebp, ebp
.next:
    cmp dword [rbx], 0
    je .finish
    lea edi, [rbx+NAME]
    call term_prefix
    jne .advance
    test ebp, ebp
    jz .first
    push rsi
    cmp ebp, -1
    je .print
    mov esi, ebp
    call term_puts
.print:
    mov esi, edi
    call term_puts
    pop rsi
    mov ebp, -1
    jmp .advance
.first:
    mov ebp, edi
.advance:
    call term_next
    jmp .next
.finish:
    test ebp, ebp
    jz .done
    cmp ebp, -1
    je .done
    mov esi, ebp
    mov edi, term_line
    call append_string
    dec edi
    mov eax, ' '
    stosw
    jmp term_measure
.done:
    ret

term_skip_spaces:
    cmp byte [rsi], ' '
    jne .done
    inc esi
    jmp term_skip_spaces
.done:
    ret

; Разбор на месте. Чтение через ESI всегда опережает запись через EDI.
; Кавычки допускают пустые строки и специальные символы внутри аргумента.
term_parse:
    mov edi, esi
    xor ebx, ebx
    mov dword [term_redirect], 0
    mov byte [term_sink], 0
    mov dword [term_out_len], 0
.next:
    call term_skip_spaces
    mov al, [rsi]
    test al, al
    jz .end
    cmp al, '|'
    je .pipe
    cmp al, '>'
    je .redirect
    cmp byte [term_sink], 2
    jb .arg
    cmp dword [term_redirect], 0
    jne .bad
    mov [term_redirect], edi
    jmp .start
.arg:
    cmp ebx, 4 * (TERM_ARGS+1)
    jae .bad
    mov [abs term_argv+rbx], edi
    add ebx, 4
.start:
    xor ah, ah
.token:
    lodsb
    test al, al
    jz .last
    test ah, ah
    jz .normal
    cmp al, ah
    jne .save
    xor ah, ah
    jmp .token
.normal:
    cmp al, '"'
    je .quote
    cmp al, 39
    je .quote
    cmp al, ' '
    je .separator
    cmp al, '>'
    je .operator
    cmp al, '|'
    je .operator
.save:
    stosb
    jmp .token
.quote:
    mov ah, al
    jmp .token
.operator:
    ; Не перетирать ещё не разобранный оператор, когда ESI = EDI+1.
    mov byte [rdi], 0
    inc edi
    cmp al, '|'
    je .pipe_read
    jmp .redirect_read
.separator:
    xor al, al
    stosb
    jmp .next
.last:
    test ah, ah
    jnz .bad
    stosb
.end:
    cmp byte [term_sink], 2
    jb .count
    cmp dword [term_redirect], 0
    je .bad
    jmp .count
.pipe:
    inc esi
.pipe_read:
    cmp byte [term_sink], 0
    jne .bad
    mov byte [term_sink], 1
    call term_skip_spaces
    cmp byte [rsi], 0
    je .bad
    mov [term_next_stage], esi
    jmp .count
.redirect:
    inc esi
.redirect_read:
    cmp byte [term_sink], 0
    jne .bad
    mov byte [term_sink], 2
    cmp byte [rsi], '>'
    jne .next
    inc esi
    inc byte [term_sink]
    jmp .next
.count:
    test ebx, ebx
    jz .bad
    mov dword [abs term_argv+rbx], term_blank
    shr ebx, 2
    dec ebx
    mov [term_argc], ebx
    clc
    ret
.bad:
    stc
    ret

term_dispatch:
    mov byte [term_piped], 0
    mov byte [term_failed], 0
    mov esi, term_line
.stage:
    call term_parse
    jc term_usage
    call term_execute
    cmp byte [term_failed], 0
    jne .done
    cmp byte [term_sink], 0
    je .screen
    cmp dword [term_out_len], FS_CAP
    ja .overflow
    mov esi, term_stream
    mov edi, term_scratch
    mov ecx, [term_out_len]
    rep movsb
    mov byte [rdi], 0
    mov ecx, [term_out_len]
    mov [term_data_len], ecx
    mov al, [term_sink]
    mov byte [term_sink], 0
    cmp al, 1
    jne .save
    mov byte [term_piped], 1
    mov esi, [term_next_stage]
    jmp .stage
.save:
    mov esi, [term_redirect]
    jmp term_store
.screen:
    cmp dword [term_row_size], 0
    jne term_newline
.done:
    ret
.overflow:
    mov esi, term_overflow
    jmp term_error

term_execute:
    mov esi, [term_argv]
    call term_find
    jnc .found
    call term_alias_find
    jc term_no_command
    mov ebx, [rbx]
.found:
    mov ebp, [rbx]
    mov esi, [term_arg1]
    cmp dword [term_argc], 1
    jne .execute
    mov edi, term_help_switch
    call term_equal
    jne .execute
    jmp term_describe
.execute:
    mov al, [term_argc]
    cmp al, [rbp+OP_MIN]
    jb term_usage
    cmp al, [rbp+OP_MAX]
    ja term_usage
    cmp byte [term_piped], 0
    je .output
    test byte [rbp+OP_CAP], STDIN
    jz .stream_error
.output:
    cmp byte [term_sink], 0
    je .run
    test byte [rbp+OP_CAP], STDOUT
    jz .stream_error
.run:
    mov edi, [term_arg2]
    jmp qword [rbp+OP_HANDLER]
.stream_error:
    mov esi, term_bad_pipe
    jmp term_error

term_no_command:
    mov esi, term_unknown
    jmp term_error
term_usage:
    mov esi, term_bad_args
    jmp term_error
term_not_dir:
    mov esi, term_need_dir
    jmp term_error
term_is_dir:
    mov esi, term_need_file
    jmp term_error
term_fs_result:
    jc term_fs_error
    ret
term_fs_error:
    mov esi, [fs_error]
term_error:
    mov byte [term_failed], 1
    mov byte [term_sink], 0
    cmp dword [term_row_size], 0
    je .ready
    call term_newline
.ready:
    mov byte [term_row_color], C_RED
    call term_puts
    mov byte [term_row_color], C_INK
    ret

; Единый вывод для консоли, конвейеров и перенаправления в MyFS3.
term_puts:
    call term_append
    jmp term_newline
term_append:
    pusha
.next:
    lodsb
    test al, al
    jz .done
    call term_emit
    jmp .next
.done:
    popa
    ret
term_emit:
    cmp byte [term_sink], 0
    jne term_capture
    cmp al, 13
    je .done
    cmp al, 10
    je term_newline
    cmp al, 32
    jae .visible
    mov al, ' '
.visible:
    push rbx
    mov bl, al
    and bl, 0xC0
    cmp bl, 0x80
    je .byte
    mov ebx, [term_columns]
    cmp [term_col], ebx
    jb .column
    call term_newline
.column:
    inc dword [term_col]
.byte:
    mov ebx, [term_row_size]
    cmp ebx, TERM_MAX_COLS*4
    jb .store
    call term_newline
    xor ebx, ebx
.store:
    mov [abs term_row+rbx], al
    inc dword [term_row_size]
    pop rbx
.done:
    ret
term_capture:
    push rbx
    mov ebx, [term_out_len]
    cmp ebx, FS_CAP
    ja .full
    mov [abs term_stream+rbx], al
    inc dword [term_out_len]
.full:
    pop rbx
    ret
term_newline:
    pusha
    cmp byte [term_sink], 0
    je .screen
    mov al, 10
    call term_capture
    popa
    ret
.screen:
    mov ebx, [term_row_size]
    mov byte [abs term_row+rbx], 0
    mov esi, term_row
    call serial_log
    mov edi, [term_tail]
    add edi, term_log
    mov al, [term_row_color]
    mov [rdi+TERM_MAX_COLS+1], al
    mov ecx, TERM_MAX_COLS
.glyph:
    cmp byte [rsi], 0
    je .end
    call utf8_next
    mov al, dl
    stosb
    dec ecx
    jnz .glyph
.end:
    xor al, al
    stosb
    add dword [term_tail], 1 << TERM_LOG_SHIFT
    and dword [term_tail], TERM_LOG_MASK
    cmp dword [term_row_count], TERM_LOG_ROWS
    jae .full
    inc dword [term_row_count]
.full:
    mov dword [term_col], 0
    mov dword [term_row_size], 0
    popa
    ret

term_blank       db 0
term_bad_pipe    db 'Command does not support this stream.', 0
term_overflow    db 'Stream exceeds 8192 bytes. Output not saved.',0
term_help_switch db '--help',0
term_argv        times TERM_ARGS+2 dd term_blank
term_arg1        equ term_argv+4
term_arg2        equ term_argv+8
term_arg3        equ term_argv+12
term_argc        dd 0
term_redirect    dd 0
term_next_stage  dd 0
term_out_len     dd 0
term_data_len    dd 0
term_sink        db 0
term_piped       db 0
term_failed      db 0
