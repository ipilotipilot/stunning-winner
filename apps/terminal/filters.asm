; Текстовые фильтры работают с общим рабочим буфером. При конвейере вход уже
; подготовлен предыдущей стадией. EBX задаёт число обязательных параметров.
term_input:
    mov eax, [term_argc]
    sub eax, ebx
    cmp byte [term_piped], 0
    jne .pipe
    cmp eax, 1
    jne .usage
    shl ebx, 2
    mov esi, [abs term_arg1+rbx]
    call term_lookup
    jc .error
    mov edi, term_scratch
    call fs_read
    jc .error
    mov [term_data_len], eax
    jmp .ready
.pipe:
    test eax, eax
    jnz .usage
.ready:
    mov esi, term_scratch
    mov ecx, [term_data_len]
    clc
    ret
.usage:
    call term_usage
    stc
    ret
.error:
    call term_fs_error
    stc
    ret

term_cmd_echo:
    xor ebx, ebx
.next:
    cmp ebx, [term_argc]
    jae .done
    test ebx, ebx
    jz .word
    mov al, ' '
    call term_emit
.word:
    mov esi, ebx
    shl esi, 2
    mov esi, [abs term_arg1+rsi]
    call term_append
    inc ebx
    jmp .next
.done:
    jmp term_newline

term_cmd_printf:
    mov ebx, 1
.next:
    lodsb
    test al, al
    jz .end
    cmp al, '%'
    je .variable
    cmp al, 92
    jne .emit
    lodsb
    cmp al, 'n'
    je .lf
    cmp al, 't'
    je .tab
    cmp al, 92
    jne term_usage
    jmp .emit
.lf:
    mov al, 10
    jmp .emit
.tab:
    mov al, 9
.emit:
    call term_emit
    jmp .next
.variable:
    lodsb
    cmp al, '%'
    je .emit
    cmp al, 's'
    jne term_usage
    cmp ebx, [term_argc]
    jae term_usage
    push rsi
    mov esi, ebx
    shl esi, 2
    mov esi, [abs term_arg1+rsi]
    call term_append
    pop rsi
    inc ebx
    jmp .next
.end:
    cmp ebx, [term_argc]
    jne term_usage
    ret

term_cmd_clip:
    call term_strlen
    jmp term_save_clip
term_cmd_pbcopy:
    xor ebx, ebx
    call term_input
    jc term_cmd_pbcopy_done
term_save_clip:
    call clip_store
    jnc term_cmd_pbcopy_done
    mov esi, term_no_clip
    jmp term_error
term_cmd_pbcopy_done:
    ret
term_cmd_paste:
    mov edi, term_scratch
    mov ecx, FS_CAP
    call clip_load
    jnc .ok
    mov esi, term_large_clip
    jmp term_error
.ok:
    mov ecx, eax
    mov esi, edi
    jmp term_print_bytes

term_cmd_tr:
    cmp byte [rsi+1], 0
    jne term_usage
    cmp byte [rdi+1], 0
    jne term_usage
    mov al, [rsi]
    mov ah, [rdi]
    test al, al
    jz term_usage
    test ah, ah
    jz term_usage
    mov [term_pair], eax
    mov ebx, 2
    call term_input
    jc .done
    test ecx, ecx
    jz .done
.next:
    lodsb
    cmp al, [term_pair]
    jne .print
    mov al, [term_pair+1]
.print:
    call term_emit
    dec ecx
    jnz .next
.done:
    ret
term_print_bytes:
    test ecx, ecx
    jz .done
.next:
    lodsb
    call term_emit
    dec ecx
    jnz .next
.done:
    ret

term_cmd_strings:
    xor ebx, ebx
    call term_input
    jc .done
    xor edx, edx
    mov edi, esi
.next:
    test ecx, ecx
    jz .flush
    lodsb
    dec ecx
    cmp al, 32
    jb .end
    cmp al, 126
    ja .end
    inc edx
    jmp .next
.end:
    call .flush
    mov edi, esi
    xor edx, edx
    jmp .next
.flush:
    cmp edx, 4
    jb .done
    push rsi
    push rcx
    mov esi, edi
    mov ecx, edx
    call term_print_bytes
    call term_newline
    pop rcx
    pop rsi
.done:
    ret

term_cmd_wc:
    xor ebx, ebx
    mov byte [term_wc_mode], 0
    cmp byte [rsi], '-'
    jne .read
    cmp byte [rsi+2], 0
    jne term_usage
    mov al, [rsi+1]
    cmp al, 'l'
    je .flag
    cmp al, 'w'
    je .flag
    cmp al, 'c'
    jne term_usage
.flag:
    mov [term_wc_mode], al
    inc ebx
.read:
    call term_input
    jc .done
    xor ebx, ebx
    xor edi, edi
    xor edx, edx
    test ecx, ecx
    jz .counts
.loop:
    lodsb
    cmp al, 10
    jne .char
    inc ebx
.char:
    cmp al, ' '
    ja .word
    xor edx, edx
    jmp .next
.word:
    test edx, edx
    jnz .next
    inc edi
    inc edx
.next:
    dec ecx
    jnz .loop
.counts:
    mov al, [term_wc_mode]
    cmp al, 'w'
    je .words
    cmp al, 'c'
    je .bytes
    mov ecx, ebx
    call term_num
    cmp al, 'l'
    je term_newline
    mov esi, term_space
    call term_append
.words:
    mov ecx, edi
    call term_num
    cmp al, 'w'
    je term_newline
    mov esi, term_space
    call term_append
.bytes:
    mov ecx, dword [term_data_len]
    call term_num
    call term_newline
.done:
    ret

; Сравнение двух документов. Первый временно хранится в term_aux.
term_cmd_cmp:
    mov byte [term_diff], 0
    jmp term_compare_files
term_cmd_diff:
    mov byte [term_diff], 1
term_compare_files:
    call term_lookup
    jc term_fs_error
    mov edi, term_scratch
    call fs_read
    jc term_fs_error
    mov [term_size_a], eax
    mov ecx, eax
    inc ecx
    mov esi, edi
    mov edi, term_aux
    rep movsb
    mov esi, [term_arg2]
    call term_lookup
    jc term_fs_error
    mov edi, term_scratch
    call fs_read
    jc term_fs_error
    mov ecx, [term_size_a]
    cmp ecx, eax
    jbe .bounded
    mov ecx, eax
.bounded:
    mov esi, term_aux
    cld
    cmp ecx, ecx
    repe cmpsb
    jne .different
    cmp eax, [term_size_a]
    jne .prefix
    mov esi, term_same
    jmp term_puts
.different:
    dec edi
.prefix:
    mov ecx, edi
    sub ecx, term_scratch-1
    mov esi, term_diff_msg
    call term_append
    call term_num
    call term_newline
    cmp byte [term_diff], 0
    je .done
    mov esi, edi
.start:
    cmp esi, term_scratch
    je .lines
    cmp byte [rsi-1], 10
    je .lines
    dec esi
    jmp .start
.lines:
    push rsi
    mov al, '<'
    call term_emit
    sub esi, term_scratch
    add esi, term_aux
.a:
    mov al, [rsi]
    inc esi
    test al, al
    jz .b
    cmp al, 10
    je .b
    call term_emit
    jmp .a
.b:
    call term_newline
    pop rsi
    mov al, '>'
    call term_emit
.b_next:
    lodsb
    test al, al
    jz term_newline
    cmp al, 10
    je term_newline
    call term_emit
    jmp .b_next
.done:
    ret

; Фильтры над строками. Разбиваем вход в term_scratch, указатели храним в
; буфере term_aux. Номер строки и длина входа проверяются до обработки.
%define FILTER_HEAD 0
%define FILTER_TAIL 1
%define FILTER_GREP 2
%define FILTER_UNIQ 3
%define FILTER_REV  4
%define FILTER_CUT  5
%define FILTER_SORT 6
term_cmd_head:
    mov byte [term_filter_kind], FILTER_HEAD
    jmp term_limit
term_cmd_tail:
    mov byte [term_filter_kind], FILTER_TAIL
term_limit:
    mov dword [term_limit_value], 10
    xor ebx, ebx
    cmp byte [rsi], '-'
    jne term_lines
    mov edi, term_n_flag
    call term_equal
    jne term_usage
    jmp term_count_arg
term_cmd_cut:
    mov byte [term_filter_kind], FILTER_CUT
    mov edi, term_c_flag
    call term_equal
    jne term_usage
term_count_arg:
    mov esi, [term_arg2]
    call term_parse_num
    jc term_usage
    cmp byte [term_filter_kind], FILTER_CUT
    jne .ok
    test eax, eax
    jz term_usage
.ok:
    mov [term_limit_value], eax
    mov ebx, 2
    jmp term_lines
term_cmd_uniq:
    mov byte [term_filter_kind], FILTER_UNIQ
    xor ebx, ebx
    jmp term_lines
term_cmd_grep:
    mov byte [term_filter_kind], FILTER_GREP
    mov ebx, 1
    jmp term_lines
term_cmd_rev:
    mov byte [term_filter_kind], FILTER_REV
    xor ebx, ebx
    jmp term_lines
term_cmd_sort:
    mov byte [term_filter_kind], FILTER_SORT
    xor ebx, ebx
    cmp byte [rsi], '-'
    jne .ready
    mov edi, term_restart_flag
    call term_equal
    jne term_usage
    inc ebx
.ready:
    mov [term_reverse], bl
term_lines:
    call term_input
    jc .return
    cmp ecx, 0
    je .return
    mov edi, term_aux
    mov ebx, esi
    add ebx, ecx
.scan:
    cmp edi, term_aux+4096
    jae .too_many
    mov [rdi], esi
    add edi, 4
.char:
    lodsb
    test al, al
    jz .binary
    cmp al, 10
    je .lf
    cmp esi, ebx
    jb .char
    jmp .indexed
.lf:
    mov byte [rsi-1], 0
    cmp esi, ebx
    jb .scan
.indexed:
    sub edi, term_aux
    shr edi, 2
    mov [term_line_count], edi
    cmp byte [term_filter_kind], FILTER_SORT
    jne .ready
    call term_sort_lines
.ready:
    jmp term_lines_output
.too_many:
    mov esi, term_too_many_lines
    jmp .error
.binary:
    mov esi, term_binary
.error:
    jmp term_error
.return:
    ret

; Сортировка вставками указателей ASCIIZ по возрастанию байтов UTF-8.
term_sort_lines:
    mov ebx, 4
    mov edx, [term_line_count]
    shl edx, 2
.next:
    cmp ebx, edx
    jae .done
    mov eax, [abs term_aux+rbx]
    mov ebp, ebx
.back:
    test ebp, ebp
    jz .place
    mov edi, [abs term_aux+rbp-4]
    mov esi, eax
.compare:
    mov cl, [rsi]
    cmp cl, [rdi]
    jb .shift
    ja .place
    test cl, cl
    jz .place
    inc esi
    inc edi
    jmp .compare
.shift:
    mov edi, [abs term_aux+rbp-4]
    mov [abs term_aux+rbp], edi
    sub ebp, 4
    jmp .back
.place:
    mov [abs term_aux+rbp], eax
    add ebx, 4
    jmp .next
.done:
    ret

term_lines_output:
    xor ebp, ebp
    mov ebx, [term_line_count]
    mov ecx, [term_limit_value]
    cmp ecx, ebx
    jae .next
    cmp byte [term_filter_kind], FILTER_HEAD
    jne .tail
    mov ebx, ecx
    jmp .next
.tail:
    cmp byte [term_filter_kind], FILTER_TAIL
    jne .next
    mov ebp, ebx
    sub ebp, ecx
.next:
    cmp ebp, ebx
    jae .done
    mov esi, ebp
    mov al, [term_filter_kind]
    cmp al, FILTER_SORT
    jne .index
    cmp byte [term_reverse], 0
    je .index
    mov esi, ebx
    dec esi
    sub esi, ebp
.index:
    shl esi, 2
    test esi, esi
    jz .first_line
    mov edi, [abs term_aux+rsi-4]
.first_line:
    mov esi, [abs term_aux+rsi]
    cmp al, FILTER_UNIQ
    jne .grep
    test ebp, ebp
    jz .print
    call term_bytes_equal
    je .skip
    jmp .print
.grep:
    cmp al, FILTER_GREP
    jne .rev
    mov edi, [term_arg1]
    call term_contains
    jc .skip
    jmp .print
.rev:
    cmp al, FILTER_REV
    jne .cut
    mov edi, esi
    call term_strlen
    add esi, ecx
.reverse:
    cmp esi, edi
    jbe .newline
    mov ecx, esi
.previous:
    dec esi
    cmp esi, edi
    jbe .emit
    cmp byte [rsi], 0x80
    jb .emit
    cmp byte [rsi], 0xC0
    jb .previous
.emit:
    sub ecx, esi
    push rsi
    call term_print_bytes
    pop rsi
    jmp .reverse
.cut:
    cmp al, FILTER_CUT
    jne .print
    mov ecx, [term_limit_value]
.char:
    cmp byte [rsi], 0
    je .newline
    mov edi, esi
    call utf8_next
    dec ecx
    jnz .char
    mov ecx, esi
    sub ecx, edi
    mov esi, edi
    call term_print_bytes
.newline:
    call term_newline
    jmp .skip
.print:
    call term_puts
.skip:
    inc ebp
    jmp .next
.done:
    ret

term_no_clip db 'Clipboard allocation failed.',0
term_large_clip db 'Clipboard exceeds 8192 bytes.',0
term_same db 'Identical',0
term_diff_msg db 'Different at byte ',0
term_binary db 'Expected UTF-8 text without NUL.',0
term_too_many_lines db 'Maximum 1024 lines per filter.',0
term_n_flag db '-n',0
term_c_flag db '-c',0
term_filter_kind db 0
term_line_count dd 0
term_limit_value dd 0
term_wc_mode db 0
term_pair dd 0
term_size_a dd 0
term_diff db 0
term_reverse db 0
