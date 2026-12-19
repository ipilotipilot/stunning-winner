; MyOS x86-64 Terminal. UTF-8 input + COM1, CP866 glyphs in the viewport.
%define TERM_MAX_COLS  126
%define TERM_INPUT     544
%define TERM_HISTORY   24
%define TERM_LOG_ROWS  512
%define TERM_LOG_SHIFT 7
%define TERM_LOG_MASK  ((TERM_LOG_ROWS << TERM_LOG_SHIFT) - 1)
%define TERM_ARGS      16

section .bss
alignb 16
term_log       resb TERM_LOG_MASK+1
term_history   resb TERM_HISTORY * TERM_INPUT
term_stream    resb FS_CAP+1
alignb 8
term_aux       resb FS_CAP+1
section .text

; Window size may change on display/scale switches. Clamp scrollback and
; truncate previously recorded wide rows only when painting a narrow window.
term_layout:
    mov eax, [client_w]
    sub eax, 16
    shr eax, 3
    cmp eax, TERM_MAX_COLS
    jbe .width
    mov eax, TERM_MAX_COLS
.width:
    mov [term_columns], eax
    sub eax, 5
    mov [term_visible], eax
    mov eax, [client_h]
    sub eax, 52
    xor edx, edx
    mov ecx, 12
    div ecx
    mov [term_rows], eax
    mov ecx, [term_row_count]
    sub ecx, eax
    jae .check
    xor ecx, ecx
.check:
    cmp ecx, [term_scroll]
    jae .done
    mov [term_scroll], ecx
.done:
    ret

term_draw:
    pusha
    call term_layout
    RECT 0, 0, [client_w], [client_h], C_WHITE
    RECT 0, 0, [client_w], 25, C_PAPER
    RECT 0, 25, [client_w], 1, C_LINE
    mov eax, [term_cwd]
    mov edi, term_path
    call fs_path
    mov esi, term_path
    jnc .path
    mov esi, [fs_error]
    jmp .path_ready
.path:
    call utf8_len
    cmp ecx, 36
    jbe .path_ready
    sub ecx, 33
.skip:
    call utf8_next
    dec ecx
    jnz .skip
    sub esi, 3
    mov word [rsi], '..'
    mov byte [rsi+2], '.'
.path_ready:
    mov eax, 8
    mov ebx, 7
    mov edi, C_INK
    call draw_text
    TEXT 320, 7, term_pgup, C_ACCENT
    TEXT 400, 7, term_pgdn, C_ACCENT

    ; EBP — индекс первой видимой строки в кольце, ECX — число строк.
    mov ecx, [term_row_count]
    sub ecx, [term_scroll]
    cmp ecx, [term_rows]
    jbe .rows
    mov ecx, [term_rows]
.rows:
    mov ebp, [term_scroll]
    add ebp, ecx
    shl ebp, TERM_LOG_SHIFT
    neg ebp
    add ebp, [term_tail]
    mov ebx, 33
    test ecx, ecx
    jz .input
.draw_row:
    push rcx
    and ebp, TERM_LOG_MASK
    lea esi, [abs term_log+rbp]
    mov ecx, [term_columns]
    movzx edi, byte [rsi+TERM_MAX_COLS+1]
    mov eax, 8
.char:
    mov dl, [rsi]
    test dl, dl
    jz .end_row
    call draw_char
    inc esi
    add eax, 8
    dec ecx
    jnz .char
.end_row:
    add ebx, 12
    add ebp, 1 << TERM_LOG_SHIFT
    pop rcx
    dec ecx
    jnz .draw_row
.input:
    cmp dword [term_scroll], 0
    je .prompt
    mov ebx, [client_h]
    sub ebx, 19
    mov eax, 8
    mov esi, term_in_scroll
    mov edi, C_MUTED
    call draw_text
    jmp .done
.prompt:
    mov eax, 8
    mov esi, term_prompt
    mov edi, C_ACCENT
    call draw_text
    mov esi, term_line
    add esi, [term_cursor]
    xor ecx, ecx
.back:
    cmp esi, term_line
    jbe .caret
    cmp ecx, [term_visible]
    je .caret
    call utf8_prev
    inc ecx
    jmp .back
.caret:
    mov edx, ecx
    mov eax, 40
    mov ecx, [term_visible]
    inc ecx
    mov edi, C_INK
    call draw_text_n
    mov eax, edx
    shl eax, 3
    add eax, 40
    mov ecx, 1
    mov edx, 12
    mov edi, C_ACCENT
    call fill_rect
    cmp dword [term_row_count], 0
    jne .done
    cmp dword [term_len], 0
    jne .done
    TEXT 42, 33, term_hint, C_MUTED
.done:
    popa
    ret

term_click:
    cmp ebx, 25
    jae .done
    cmp eax, 320
    jb .done
    cmp eax, 400
    jb term_page_up
    jmp term_page_down
.done:
    ret

term_page_up:
    mov eax, [term_row_count]
    sub eax, [term_rows]
    jbe .done
    mov ecx, [term_rows]
    dec ecx
    add [term_scroll], ecx
    cmp [term_scroll], eax
    jbe .done
    mov [term_scroll], eax
.done:
    ret

term_page_down:
    mov ecx, [term_rows]
    dec ecx
    sub [term_scroll], ecx
    jnc .done
    mov dword [term_scroll], 0
.done:
    ret


term_key:
    cmp dword [sh_foreground],0
    jne sh_foreground_key
    cmp al, 32
    jae .edit
    cmp ah, 0x49
    je term_page_up
    cmp ah, 0x51
    je term_page_down
.edit:
    mov dword [term_scroll], 0
    mov ebx, [term_cursor]
    mov ecx, [term_len]
    cmp al, 13
    je term_submit
    cmp al, 9
    je term_complete
    cmp al, 18                 ; Ctrl+R
    je term_search_history
    cmp al, 8
    je .backspace
    cmp al, 27
    je term_reset_line
    cmp al, 32
    jb .special
    cmp al, 127
    je .done
    call key_utf8
    mov edx, 1
    test ah, ah
    jz .space
    inc edx
.space:
    add ecx, edx
    cmp ecx, TERM_INPUT
    jae .done
    sub ecx, edx
    mov esi, term_line
    add esi, ecx
    mov edi, esi
    add edi, edx
    sub ecx, ebx
    inc ecx
    std
    rep movsb
    cld
    mov [abs term_line+rbx], al
    cmp edx, 1
    je .insert
    mov [abs term_line+rbx+1], ah
.insert:
    add [term_len], edx
    add [term_cursor], edx
    ret
.special:
    cmp ah, 0x48
    je term_older
    cmp ah, 0x50
    je term_newer
    cmp ah, 0x53
    je .delete
    cmp ah, 0x47
    je .home
    cmp ah, 0x4f
    je .end
    cmp ah, 0x4b
    je .left
    cmp ah, 0x4d
    jne .done
    cmp ebx, ecx
    jae .done
    lea esi, [abs term_line+rbx]
    call utf8_next
    sub esi, term_line
    mov [term_cursor], esi
    ret
.home:
    mov dword [term_cursor], 0
    ret
.end:
    mov [term_cursor], ecx
.done:
    ret
.left:
    test ebx, ebx
    jz .done
    lea esi, [abs term_line+rbx]
    call utf8_prev
    sub esi, term_line
    mov [term_cursor], esi
    ret
.backspace:
    test ebx, ebx
    jz .done
    call .left
    mov ebx, [term_cursor]
.delete:
    cmp ebx, ecx
    jae .done
    lea edi, [abs term_line+rbx]
    mov esi, edi
    call utf8_next
    mov eax, esi
    sub eax, edi
    sub [term_len], eax
    add ecx, term_line+1
    sub ecx, esi
    rep movsb
    ret

; История — кольцо записей фиксированного размера. Номер 0 задаёт самую старую строку.
term_hist_offset:
    add eax, [term_hist_first]
    cmp eax, TERM_HISTORY
    jb .ok
    sub eax, TERM_HISTORY
.ok:
    imul eax, TERM_INPUT
    add eax, term_history
    ret

; EAX — номер, EDI — буфер TERM_INPUT.
term_hist_read:
    call term_hist_offset
    mov esi, eax
    mov ecx, TERM_INPUT/8
    rep movsq
    ret
term_history_save:
    mov eax, [term_hist_count]
    cmp eax, TERM_HISTORY
    jb .grow
    mov eax, [term_hist_first]
    inc eax
    cmp eax, TERM_HISTORY
    jb .wrap
    xor eax, eax
.wrap:
    mov [term_hist_first], eax
    mov eax, TERM_HISTORY-1
    jmp .write
.grow:
    inc dword [term_hist_count]
.write:
    call term_hist_offset
    mov edi, eax
    mov esi, term_line
    mov ecx, TERM_INPUT/8
    rep movsq
    ret

term_older:
    xor edx, edx
    jmp term_back
term_search_history:
    mov edx, 1
term_back:
    mov eax, [term_hist_pos]
    test eax, eax
    jz .done
    cmp eax, [term_hist_count]
    jne .previous
    mov esi, term_line
    mov edi, term_draft
    mov ecx, TERM_INPUT/8
    rep movsq
.previous:
    dec eax
    test edx, edx
    jz term_recall
    push rax
    mov edi, term_scratch
    call term_hist_read
    mov esi, term_scratch
    mov edi, term_draft
    call term_contains
    pop rax
    jnc term_recall
    test eax, eax
    jnz .previous
.done:
    ret
term_newer:
    mov eax, [term_hist_pos]
    cmp eax, [term_hist_count]
    jae term_back.done
    inc eax
term_recall:
    mov [term_hist_pos], eax
    mov edi, term_line
    cmp eax, [term_hist_count]
    jne .read
    mov esi, term_draft
    mov ecx, TERM_INPUT/8
    rep movsq
    jmp term_measure
.read:
    call term_hist_read
term_measure:
    mov esi, term_line
    call term_strlen
    mov [term_len], ecx
    mov [term_cursor], ecx
    ret

term_submit:
    mov byte [term_row_color], C_ACCENT
    mov esi, term_prompt
    call term_append
    mov esi, term_line
    call term_puts
    mov byte [term_row_color], C_INK
    call term_skip_spaces
    cmp byte [rsi], 0
    je term_reset_line
    call term_history_save
    call term_dispatch
term_reset_line:
    mov byte [term_line], 0
    mov dword [term_len], 0
    mov dword [term_cursor], 0
    mov eax, [term_hist_count]
    mov [term_hist_pos], eax
    ret

%include "apps/terminal/shell.asm"
%include "apps/terminal/commands.asm"
%include "apps/terminal/filters.asm"
%include "apps/terminal/diagnostics.asm"
%include "apps/terminal/registry.asm"

term_prompt     db 'os> ', 0
term_hint       db 'Type help for commands. Tab completes a name.', 0
term_pgup       db 'Page up', 0
term_pgdn       db 'Page down', 0
term_in_scroll  db 'Scrollback   |   PgDn or type to return', 0
term_unknown    db 'Unknown command. Type help.', 0
term_bad_args   db 'Invalid arguments. Type help NAME.', 0
term_need_dir   db 'Not a directory.', 0
term_need_file  db 'Expected a file.', 0
term_root       db '/', 0
term_space      db '  ', 0
term_bytes      db ' B', 0
term_empty      db '(empty)', 0
term_rows       dd 21
term_columns    dd 58
term_visible    dd 53
term_cwd        dd 0
term_row_count  dd 0
term_tail       dd 0
term_scroll     dd 0
term_col        dd 0
term_row_size   dd 0
term_len        dd 0
term_cursor     dd 0
term_hist_count dd 0
term_hist_first dd 0
term_hist_pos   dd 0
term_row        times TERM_MAX_COLS * 4 + 1 db 0
term_row_color  db C_INK
term_line       times TERM_INPUT db 0
term_draft      times TERM_INPUT db 0
term_path       times FS_PATH db 0
