bits 64
; Native editor. Document/clipboard addresses are low virtual pointers.
; Positions are bounded UTF-8 byte offsets, rows and columns count characters.
ED_MAX     equ FS_CLUSTERS * 512
ED_OPEN    equ 1
ED_SAVE_AS equ 2
ED_CONFIRM equ 3
ED_FIND    equ 4
ED_REPLACE equ 5
ED_WITH    equ 6

; Shared clipboard. ESI + ECX bytes to store. EDI + ECX capacity to load.
; Stores preserve all registers, loads return EAX byte count. CF on failure.
; Replace only after successful allocation, so a failed Cut cannot lose data.
clip_store:
    cmp ecx, ED_MAX
    ja clip_overflow
    pusha
    test ecx, ecx
    jz .clear
    cmp ecx, [clip_cap]
    jbe .copy
    push rsi
    push rcx
    mov edi, ecx
    call kmalloc
    test rax, rax
    jz .fail
    mov edi, [clip_data]
    mov [clip_data], eax
    test edi, edi
    jz .installed
    call kfree
.installed:
    pop rcx
    pop rsi
    mov [clip_cap], ecx
.copy:
    mov [clip_size], ecx
    mov edi, [clip_data]
    rep movsb
    popa
    clc
    ret
.clear:
    mov edi, [clip_data]
    test edi, edi
    jz .cleared
    call kfree
.cleared:
    mov dword [clip_data], 0
    mov dword [clip_cap], 0
    mov dword [clip_size], 0
    popa
    clc
    ret
.fail:
    pop rcx
    pop rsi
    popa
clip_overflow:
    stc
    ret
clip_load:
    cmp ecx, [clip_size]
    jb clip_overflow
    mov eax, [clip_size]
    pusha
    mov esi, [clip_data]
    mov ecx, eax
    rep movsb
    popa
    clc
    ret
clip_size dd 0
clip_cap  dd 0
clip_data dd 0

; EAX requested payload bytes. Grow by 50% or to the exact size on
; allocation pressure. Keep a separate byte for the UTF-8 end marker.
editor_reserve:
    cmp eax, [ed_capacity]
    jbe .ready
    pusha
    mov ebx, eax
    mov edi, [ed_capacity]
    shr edi, 1
    add edi, [ed_capacity]
    cmp edi, 1024
    jae .next
    mov edi, 1024
.next:
    cmp edi, ebx
    cmovb edi, ebx
    mov eax, ED_MAX
    cmp edi, eax
    cmova edi, eax
.retry:
    mov ebp, edi
    inc edi
    call kmalloc
    test rax, rax
    jnz .copy
    cmp ebp, ebx
    je .failure
    mov edi, ebx
    jmp .retry
.copy:
    mov edi, eax
    mov esi, [ed_data]
    mov ecx, [ed_length]
    inc ecx
    rep movsb
    mov edi, [ed_data]
    mov [ed_data], eax
    mov [ed_capacity], ebp
    cmp edi, ed_empty
    je .ok
    call kfree
.ok:
    popa
.ready:
    clc
    ret
.failure:
    popa
    stc
    ret

editor_number:
    pusha
    mov edi, ed_number
    call decimal
    popa
    ret

; Cache window geometry independently so background repaints of other apps
; cannot change the coordinates used to dispatch the next event.
editor_layout:
    mov eax, [client_h]
    sub eax, 48
    mov [ed_footer], eax
    sub eax, 64
    xor edx, edx
    mov ecx, 12
    div ecx
    mov [ed_rows], eax
    imul eax, 12
    add eax, 58
    mov [ed_bottom], eax
    mov eax, [client_w]
    sub eax, 164
    shr eax, 3
    mov [ed_path_cols], eax
    mov eax, [client_w]
    sub eax, 120
    mov [ed_size_x], eax
    add eax, 68
    mov [ed_bytes_x], eax
    mov eax, 42
    cmp dword [ed_length], 9999   ; 9999 line feeds can reach line 10000
    jb .width
    mov eax, 66
.width:
    mov [ed_gutter], eax
    add eax, 10
    mov [ed_text_x], eax
    mov ecx, [client_w]
    sub ecx, eax
    sub ecx, 12
    shr ecx, 3
    mov [ed_cols], ecx
    ret

editor_draw:
    call editor_layout
    cmp byte [ed_mode],ED_OPEN
    je p4_picker_draw
    cmp byte [ed_mode],ED_SAVE_AS
    je p4_picker_draw
    mov r8d, [ed_data]
    call editor_position
    RECT 0, 0, [client_w], [client_h], C_WHITE
    RECT 0, 0, [client_w], 54, C_PAPER
    BUTTON   8, 6, 56, ed_new_label
    BUTTON  68, 6, 60, ed_open_label
    BUTTON 132, 6, 60, ed_save_label
    BUTTON 196, 6, 80, ed_save_as_label
    BUTTON 280, 6, 60, ed_find_label
    BUTTON 344, 6, 62, ed_up_label
    BUTTON 410, 6, 62, ed_down_label
    mov esi, ed_untitled
    cmp dword [ed_id], 0
    je .name
    call editor_check_id
    mov esi, ed_detached
    jc .name
    mov eax, [ed_id]
    mov edi, ed_path
    call fs_path
    mov esi, ed_path
    mov ecx, [ed_path_cols]
    call path_tail
.name:
    mov eax, 24
    mov ebx, 35
    mov edi, C_INK
    call draw_text
    cmp byte [editor_dirty], 0
    je .size
    TEXT 10, 35, ed_star, C_ACCENT
.size:
    mov eax, [ed_length]
    call editor_number
    TEXT [ed_size_x], 35, ed_number, C_MUTED
    TEXT [ed_bytes_x], 35, ed_bytes, C_MUTED
    mov edx, [ed_footer]
    sub edx, 54
    RECT 0, 54, [ed_gutter], edx, C_PAPER
    RECT [ed_gutter], 54, 1, edx, C_LINE
    mov r8d, [ed_data]
    call editor_range
    mov [ed_low], ebx
    mov [ed_high], edx
    mov eax, [ed_top]
    xor ebx, ebx
    call editor_seek
    mov [ed_view_offset], esi
    mov ebp, [ed_top]
    mov [ed_view_row], ebp
    mov ebx, 58
.line:
    push rsi
    mov eax, ebp
    inc eax
    call editor_number
    mov esi, ed_number
    mov eax, 6
    mov edi, C_MUTED
    call draw_text
    pop rsi
    mov ecx, [ed_left]
    call editor_skip
    mov eax, [ed_text_x]
    mov ecx, [ed_cols]
.glyph:
    cmp byte [r8+rsi], 0
    je .next
    cmp byte [r8+rsi], 10
    je .next
    cmp esi, [ed_low]
    jb .normal
    cmp esi, [ed_high]
    jae .normal
    push rcx
    mov ecx, 8
    mov edx, 12
    mov edi, C_BLUE
    call fill_rect
    pop rcx
.normal:
    add esi, r8d
    push r8
    call utf8_next
    pop r8
    sub esi, r8d
    mov edi, C_INK
    call draw_char
    add eax, 8
    dec ecx
    jnz .glyph
    call editor_line_end
.next:
    cmp byte [r8+rsi], 0
    je .caret
    inc esi
    inc ebp
    add ebx, 12
    cmp ebx, [ed_bottom]
    jb .line
.caret:
    mov eax, [ed_col]
    sub eax, [ed_left]
    shl eax, 3
    add eax, [ed_text_x]
    dec eax
    mov ebx, [ed_row]
    sub ebx, [ed_top]
    imul ebx, 12
    add ebx, 58
    mov ecx, 1
    mov edx, 12
    mov edi, C_ACCENT
    call fill_rect
    RECT 0, [ed_footer], [client_w], 48, C_LIGHT
    cmp byte [ed_mode], ED_CONFIRM
    je .warning
    cmp byte [ed_mode], 0
    je .status
    movzx esi, byte [ed_mode]
    shl esi, 2
    mov esi, [ed_prompts + rsi]
    mov edi, ed_input
    mov edx, [ed_error]
    jmp path_prompt_draw
.warning:
    APP_STATUS 12, 42, ed_warning, C_RED
    APP_STATUS 12, 24, ed_warning_hint, C_INK
    APP_CHOICE 296, 84, ed_discard
    APP_CHOICE 386, 84, path_cancel
    ret
.status:
    APP_STATUS 12, 40, ed_ln, C_MUTED
    mov eax, [ed_row]
    inc eax
    call editor_number
    APP_STATUS 36, 40, ed_number, C_INK
    APP_STATUS 106, 40, ed_column, C_MUTED
    mov eax, [ed_col]
    inc eax
    call editor_number
    APP_STATUS 140, 40, ed_number, C_INK
    mov esi, ed_ready
    mov edi, C_MUTED
    cmp byte [editor_dirty], 0
    je .message
    mov esi, ed_modified
    mov edi, C_ACCENT
.message:
    mov eax, 211
    mov ebx, [ed_footer]
    add ebx, 8
    call draw_text
    mov esi, [ed_error]
    mov edi, C_RED
    test esi, esi
    jnz .foot
    mov esi, ed_hint
    mov edi, C_MUTED
.foot:
    mov eax, 12
    mov ebx, [ed_footer]
    add ebx, 26
    call draw_text
    ret

; The file and clipboard are validated before becoming editable. A byte
; with high bits 10 therefore always continues the preceding code point.
editor_next:
    inc esi
    mov dl, [r8+rsi]
    and dl, 0xC0
    cmp dl, 0x80
    je editor_next
    ret
editor_prev:
    dec esi
    mov dl, [r8+rsi]
    and dl, 0xC0
    cmp dl, 0x80
    je editor_prev
    ret

; Compute the logical line and column and keep the caret in the viewport.
editor_position:
    mov esi, [ed_cache]
    mov eax, [ed_row]
    mov ebx, [ed_col]
    cmp esi, [ed_pos]
    jbe .scan
    xor esi, esi
    xor eax, eax
    xor ebx, ebx
.scan:
    cmp esi, [ed_pos]
    jae .found
    inc ebx
    cmp byte [r8+rsi], 10
    jne .next
    inc eax
    xor ebx, ebx
.next:
    call editor_next
    jmp .scan
.found:
    mov [ed_cache], esi
    mov [ed_row], eax
    mov [ed_col], ebx
    mov edi, ed_top
    mov ecx, [ed_rows]
    call .scroll
    mov eax, ebx
    mov edi, ed_left
    mov ecx, [ed_cols]
.scroll:
    cmp eax, [rdi]
    jb .adjust
    sub eax, ecx
    inc eax
    cmp eax, [rdi]
    jle .done
.adjust:
    mov [rdi], eax
.done:
    ret

; ESI = starting byte. Stop at LF or the document end, whichever comes first.
editor_line_end:
    cmp byte [r8+rsi], 0
    je .done
    cmp byte [r8+rsi], 10
    je .done
    inc esi
    jmp editor_line_end
.done:
    ret

; EAX = requested line, EBX = column. ESI returns a clamped UTF-8 byte offset.
editor_seek:
    xor esi, esi
    cmp eax, [ed_view_row]
    jb .row
    sub eax, [ed_view_row]
    mov esi, [ed_view_offset]
.row:
    test eax, eax
    jz .column
    call editor_line_end
    cmp byte [r8+rsi], 0
    je .column
    inc esi
    dec eax
    jmp .row
.column:
    mov ecx, ebx
editor_skip:
    jrcxz .done
    cmp byte [r8+rsi], 0
    je .done
    cmp byte [r8+rsi], 10
    je .done
    call editor_next
    loop editor_skip
.done:
    ret

editor_click:
    cmp byte [ed_mode],ED_OPEN
    je p4_picker_click
    cmp byte [ed_mode],ED_SAVE_AS
    je p4_picker_click
    mov r8d, [ed_data]
    cmp byte [ed_mode], 0
    je .normal
    cmp byte [ed_mode], ED_CONFIRM
    jne .path
    cmp eax, 296
    jb .done
    cmp eax, 328
    jae .path
    mov eax, 328
.path:
    sub ebx, [ed_footer]
    call path_click
    jc .done
    cmp byte [ed_mode], ED_CONFIRM
    jne .key
    cmp al, 13
    jne .key
    mov al, 'y'
.key:
    jmp editor_input
.normal:
    mov dword [ed_error], 0
    cmp ebx, 6
    jb .done
    cmp ebx, 28
    jae .content
    mov esi, ed_buttons
.button:
    cmp eax, [rsi]
    jb .done
    cmp eax, [rsi+4]
    jb .action
    add esi, 12
    cmp esi, ed_buttons_end
    jb .button
    ret
.action:
    mov esi, [rsi+8]
    jmp rsi
.content:
    cmp ebx, 58
    jb .done
    cmp ebx, [ed_bottom]
    jae .done
    sub eax, [ed_text_x]
    jns .column
    xor eax, eax
.column:
    shr eax, 3
    add eax, [ed_left]
    xchg eax, ebx
    sub eax, 58
    xor edx, edx
    mov ecx, 12
    div ecx
    add eax, [ed_top]
    jmp editor_goto
.done:
    ret

editor_key:
editor_input:
    mov r8d, [ed_data]
    mov dword [ed_error], 0
    cmp byte [ed_mode], 0
    je .normal
    cmp byte [ed_mode],ED_OPEN
    je p4_picker_key
    cmp byte [ed_mode],ED_SAVE_AS
    je p4_picker_key
    cmp al, 27
    je editor_cancel
    cmp byte [ed_mode], ED_CONFIRM
    jne .path
    or al, 32
    cmp al, 'n'
    je editor_cancel
    cmp al, 'y'
    jne .done
    call editor_cancel
    mov esi, [ed_pending]
    jmp rsi
.path:
    cmp al, 13
    je editor_accept
    mov edi, ed_input
    jmp path_key
.normal:
    cmp al, 19                    ; Ctrl+S
    je editor_save
    cmp al, 1                     ; Ctrl+A
    je editor_save_as
    cmp al, 14                    ; Ctrl+N
    je editor_new
    cmp al, 15                    ; Ctrl+O
    je editor_open
    cmp al, 6                     ; Ctrl+F
    je editor_find
    cmp al, 7                     ; Ctrl+G
    je editor_next_match
    cmp al, 18                    ; Ctrl+R
    je editor_replace_prompt
    cmp al, 12                    ; Ctrl+L
    je editor_select_all
    cmp al, 3                     ; Ctrl+C
    je editor_copy
    cmp al, 24                    ; Ctrl+X
    je editor_cut
    cmp al, 22                    ; Ctrl+V
    je editor_paste
    cmp al, 27
    je editor_deselect
    cmp al, 13
    je .enter
    cmp al, 8
    je editor_backspace
    cmp al, 32
    jb .special
    cmp al, 127
    jne editor_insert
.special:
    cmp ah, 0x53
    je editor_delete
    cmp ah, 0x4B
    je .left
    cmp ah, 0x4D
    je .right
    cmp ah, 0x47
    je .home
    cmp ah, 0x4F
    je .end
    cmp ah, 0x48
    je .up
    cmp ah, 0x50
    je .down
    cmp ah, 0x49
    je editor_page_up
    cmp ah, 0x51
    je editor_page_down
.done:
    ret
.enter:
    mov al, 10
    jmp editor_insert
.left:
    mov esi, [ed_pos]
    test esi, esi
    jz .done
    call editor_prev
    jmp editor_set_cursor
.right:
    mov esi, [ed_pos]
    cmp esi, [ed_length]
    je .done
    call editor_next
    jmp editor_set_cursor
.home:
    mov esi, [ed_pos]
.start:
    test esi, esi
    jz editor_set_cursor
    cmp byte [r8+rsi-1], 10
    je editor_set_cursor
    dec esi
    jmp .start
.end:
    mov esi, [ed_pos]
    call editor_line_end
    jmp editor_set_cursor
.up:
    mov edx, -1
    jmp editor_vertical
.down:
    mov edx, 1
    jmp editor_vertical
editor_page_up:
    mov edx, [ed_rows]
    neg edx
    jmp editor_vertical
editor_page_down:
    mov edx, [ed_rows]
editor_vertical:
    push rdx
    call editor_position
    pop rdx
    mov eax, [ed_row]
    mov ebx, [ed_col]
    add eax, edx
    jns editor_goto
    xor eax, eax
editor_goto:
    call editor_seek
editor_set_cursor:
    mov [ed_pos], esi
    test byte [key_mod], 3
    jz editor_deselect
    ret
editor_deselect:
    mov esi, [ed_pos]
    mov [ed_anchor], esi
.done:
    ret

editor_select_all:
    mov dword [ed_anchor], 0
    mov eax, [ed_length]
    mov [ed_pos], eax
    ret

; The selected interval is [EBX,EDX). Zero width means a single caret.
editor_range:
    mov ebx, [ed_anchor]
    mov edx, [ed_pos]
    cmp ebx, edx
    jbe .done
    xchg ebx, edx
.done:
    ret

editor_copy:
    call editor_range
    sub edx, ebx
    jz .empty
    mov esi, [ed_data]
    add esi, ebx
    mov ecx, edx
    call clip_store
    jc .failed
    LOG ed_log_copy
.empty:
    clc
    ret
.failed:
    call editor_memory
    stc
    ret

editor_cut:
    call editor_copy
    jc .done
    jmp editor_erase
.done:
    ret

editor_paste:
    mov ecx, [clip_size]
    test ecx, ecx
    jz .done
    mov esi, [clip_data]
    call editor_validate
    jc editor_binary
    jmp editor_replace
.done:
    ret

editor_insert:
    call key_utf8
    mov [ed_char], eax
    mov esi, ed_char
    mov ecx, 1
    test ah, ah
    jz editor_replace
    inc ecx
    jmp editor_replace

editor_backspace:
    mov esi, [ed_pos]
    cmp esi, [ed_anchor]
    jne editor_erase
    test esi, esi
    jz .done
    call editor_prev
    mov [ed_anchor], esi
.done:
    jmp editor_erase

editor_delete:
    mov esi, [ed_pos]
    cmp esi, [ed_anchor]
    jne editor_erase
    cmp esi, [ed_length]
    je .done
    call editor_next
    mov [ed_anchor], esi
.done:
editor_erase:
    xor ecx, ecx

; The insertion source must be outside the document (input field,
; clipboard, or encoded key), because reserve can move the backing block.
editor_replace:
    call editor_range
    mov eax, [ed_length]
    sub eax, edx
    add eax, ebx
    add eax, ecx
    jc editor_full
    cmp eax, ED_MAX
    ja editor_full
    cmp ebx, edx
    jne .change
    test ecx, ecx
    jz .done
.change:
    call editor_reserve
    jc editor_memory
    ; Cached positions before the edit remain valid. Invalidate others.
    cmp ebx, [ed_cache]
    jae .view
    mov dword [ed_cache], 0
    mov dword [ed_row], 0
    mov dword [ed_col], 0
.view:
    cmp ebx, [ed_view_offset]
    jae .shift
    mov dword [ed_view_row], 0
    mov dword [ed_view_offset], 0
.shift:
    push rsi
    push rcx
    mov esi, edx
    mov edi, ebx
    add edi, ecx
    mov [ed_pos], edi
    mov [ed_anchor], edi
    mov ecx, [ed_length]
    mov [ed_length], eax
    sub ecx, esi
    inc ecx                    ; move the terminator as well
    add esi, [ed_data]
    add edi, [ed_data]
    cmp edi, esi
    je .insert
    jb .forward
    lea rsi, [rsi+rcx-1]
    lea rdi, [rdi+rcx-1]
    std
.forward:
    rep movsb
    cld
.insert:
    pop rcx
    pop rsi
    mov edi, [ed_data]
    add edi, ebx
    rep movsb
    mov byte [editor_dirty], 1
.done:
    ret
editor_full:
    mov esi, ed_full
    jmp editor_error
editor_memory:
    mov esi, ed_no_memory
    jmp editor_error

; Validate UTF-8 before replacing an existing buffer. NUL is reserved for
; the end sentinel. Reject truncated, overlong, surrogate or >U+10FFFF forms.
editor_validate:
    pusha
    mov edi, esi
    add edi, ecx
.next:
    cmp esi, edi
    je .ok
    lodsb
    test al, al
    jz .bad
    cmp al, 0x80
    jb .next
    cmp al, 0xC2
    jb .bad
    cmp al, 0xF4
    ja .bad
    cmp esi, edi
    je .bad
    mov ecx, 1
    cmp al, 0xE0
    jb .continuation
    inc ecx
    cmp al, 0xF0
    jb .three
    inc ecx
    cmp al, 0xF0
    jne .highest
    cmp byte [rsi], 0x90
    jb .bad
.highest:
    cmp al, 0xF4
    jne .continuation
    cmp byte [rsi], 0x8F
    ja .bad
    jmp .continuation
.three:
    cmp al, 0xE0
    jne .surrogate
    cmp byte [rsi], 0xA0
    jb .bad
.surrogate:
    cmp al, 0xED
    jne .continuation
    cmp byte [rsi], 0xA0
    jae .bad
.continuation:
    cmp esi, edi
    jae .bad
    lodsb
    and al, 0xC0
    cmp al, 0x80
    jne .bad
    loop .continuation
    jmp .next
.bad:
    stc
    popa
    ret
.ok:
    clc
    popa
    ret

editor_binary:
    mov esi, ed_invalid
    jmp editor_error


editor_find:
    mov byte [ed_mode], ED_FIND
    jmp editor_query
editor_replace_prompt:
    mov byte [ed_mode], ED_REPLACE
editor_query:
    mov byte [ed_input], 0
    ret

editor_accept_query:
    cmp byte [ed_mode], ED_WITH
    je .replace
    cmp byte [ed_input], 0
    je .invalid
    mov esi, ed_input
    mov edi, ed_pattern
    mov ecx, FS_PATH
    rep movsb
    jmp editor_next_match
.invalid:
    mov esi, ed_empty_query
    jmp editor_error
.replace:
    mov esi, ed_input
    xor ecx, ecx
    mov edi, esi
.count:
    cmp byte [rdi], 0
    je .write
    inc edi
    inc ecx
    jmp .count
.write:
    call editor_replace
    cmp dword [ed_error], 0
    jne .done
    LOG ed_log_replace
    jmp editor_cancel
.done:
    ret

; Exact UTF-8 search from the caret with one wrap. A valid UTF-8 needle
; cannot match halfway through a multibyte character.
editor_next_match:
    cmp byte [ed_pattern], 0
    je editor_find
    mov ebx, [ed_pos]
    mov ecx, [ed_length]
    jrcxz .missing
.start:
    cmp ebx, [ed_length]
    jb .try
    xor ebx, ebx
.try:
    mov edi, ebx
    mov esi, ed_pattern
.compare:
    lodsb
    test al, al
    jz .hit
    cmp al, [r8+rdi]
    jne .advance
    inc edi
    jmp .compare
.advance:
    inc ebx
    loop .start
.missing:
    mov esi, ed_no_match
    jmp editor_error
.hit:
    mov [ed_anchor], ebx
    mov [ed_pos], edi
    LOG ed_log_match
    cmp byte [ed_mode], ED_REPLACE
    jne editor_cancel
    mov byte [ed_mode], ED_WITH
    jmp editor_query

; Shell hook for shutdown/reboot and document replacement. ESI holds the
; continuation address. Keep the old buffer until the replacement succeeds.
editor_confirm:
    mov [ed_pending], esi
    mov al, APP_EDITOR
    call window_open
    mov byte [ed_mode], ED_CONFIRM
    mov esi, ed_log_warning
    jmp serial_log

editor_close:
    mov esi, .close
    cmp byte [editor_dirty], 0
    jne editor_confirm
.close:
    call editor_reset
    mov al, APP_EDITOR
    jmp window_close

editor_new:
    mov esi, editor_reset
    cmp byte [editor_dirty], 0
    jne editor_confirm
editor_reset:
    mov edi, [ed_data]
    cmp edi, ed_empty
    je .reset
    call kfree
.reset:
    mov dword [ed_data], ed_empty
    mov dword [ed_capacity], 0
    mov dword [ed_id], 0
    mov dword [ed_length], 0
editor_rewind:
    mov dword [ed_row], 0
    mov dword [ed_col], 0
    mov dword [ed_cache], 0
    mov dword [ed_view_offset], 0
    mov dword [ed_view_row], 0
    mov byte [editor_dirty], 0
    mov dword [ed_pos], 0
    mov dword [ed_anchor], 0
    mov dword [ed_top], 0
    mov dword [ed_left], 0
editor_cancel:
    mov byte [ed_mode], 0
    mov dword [ed_error], 0
    ret

editor_open:
    mov byte [ed_mode], ED_OPEN
    jmp editor_prompt
editor_save_as:
    mov byte [ed_mode], ED_SAVE_AS

editor_prompt:
    jmp p4_picker_init

editor_accept:
    cmp byte [ed_mode], ED_FIND
    jae editor_accept_query
    mov eax, [ed_base]
    test eax, eax
    jz .dispatch
    cmp byte [ed_input], '/'
    je .absolute
    call fs_stat
    jc editor_changed
    mov edx, [rsi+48]
    cmp edx, [ed_base_stamp]
    jne editor_changed
    jmp .dispatch
.absolute:
    xor eax, eax
.dispatch:
    mov esi, ed_input
    cmp byte [ed_mode], ED_SAVE_AS
    je .create
    call fs_lookup
    jc editor_failure
    jmp editor_request
.create:
    mov ecx, [ed_length]
    mov edi, [ed_data]
    call fs_save_new
    jc p4_existing
    mov [ed_id], eax
    jmp editor_saved

; EAX = file ID, called by Files, Terminal, or by the editor's Open prompt.
editor_open_id:
editor_request:
    mov [ed_requested], eax
    call fs_stat
    jc editor_failure
    cmp bl, 1
    jne .not_file
    mov eax, [rsi+48]
    mov [ed_requested_stamp], eax
    mov esi, editor_load
    cmp byte [editor_dirty], 0
    jne editor_confirm
    mov al, APP_EDITOR
    call window_open
    jmp editor_load
.not_file:
    mov esi, ed_is_folder
    jmp editor_error

editor_load:
    mov eax, [ed_requested]
    call fs_stat
    jc editor_changed
    mov edx, [rsi+48]
    cmp edx, [ed_requested_stamp]
    jne editor_changed
    cmp ecx, ED_MAX
    ja editor_full
    ; Read into a candidate. Reject without losing the previous document
    ; on a read, allocation, CRC or UTF-8 error.
    movzx edx, word [rsi+52]
    mov [ed_requested_crc], edx
    mov ebx, ecx
    lea edi, [rcx+1]
    call kmalloc
    test rax, rax
    jz editor_memory
    mov ebp, eax
    mov edi, eax
    mov eax, [ed_requested]
    mov ecx, ebx
    call fs_read_large
    jc .failed
    mov esi, ebp
    mov ecx, eax
    call editor_validate
    jc .invalid
    mov edi, [ed_data]
    mov [ed_data], ebp
    mov [ed_capacity], ebx
    mov [ed_length], eax
    mov [ed_source_length], eax
    mov edx, [ed_requested_crc]
    mov [ed_crc], edx
    cmp edi, ed_empty
    je .installed
    call kfree
.installed:
    mov eax, [ed_requested]
    mov [ed_id], eax
    mov eax, [ed_requested_stamp]
    mov [ed_stamp], eax
    call p4_remember_document_parent
    LOG ed_log_opened
    jmp editor_rewind
.failed:
    mov edi, ebp
    call kfree
    jmp editor_failure
.invalid:
    mov edi, ebp
    call kfree
    jmp editor_binary

; Guard against replacement, deletion or a content edit from another app.
editor_check_id:
    mov eax, [ed_id]
    call fs_stat
    jc .changed
    mov edx, [rsi+48]
    cmp edx, [ed_stamp]
    jne .changed
    cmp ecx, [ed_source_length]
    jne .changed
    movzx edx, word [rsi+52]
    cmp edx, [ed_crc]
    jne .changed
    clc
    ret
.changed:
    stc
    ret

editor_save:
    cmp dword [ed_id], 0
    je editor_save_as
    call editor_check_id
    jc editor_changed
    mov ecx, [ed_length]
    mov esi, [ed_data]
    call fs_write
    jc editor_failure
editor_saved:
    mov eax, [ed_id]
    call fs_stat
    jc editor_failure
    mov [ed_source_length], ecx
    mov eax, [rsi+48]
    mov [ed_stamp], eax
    movzx eax, word [rsi+52]
    mov [ed_crc], eax
    mov byte [editor_dirty], 0
    call p4_remember_document_parent
    LOG ed_log_saved
    jmp editor_cancel

editor_changed:
    mov byte [ed_mode], 0
    mov esi, ed_changed
    jmp editor_error
editor_failure:
    mov esi, [fs_error]
editor_error:
    mov [ed_error], esi
    mov esi, ed_log_error
    call serial_log
    mov esi, [ed_error]
    jmp serial_log

ed_prompts:
    dd 0,ed_open_prompt,ed_save_prompt,0,ed_search_prompt,ed_replace_prompt,ed_with_prompt
ed_buttons:
    dd 8,64,editor_new, 68,128,editor_open, 132,192,editor_save
    dd 196,276,editor_save_as, 280,340,editor_find
    dd 344,406,editor_page_up, 410,472,editor_page_down
ed_buttons_end:
ed_ln           db 'Ln',0
ed_column       db 'Col',0
ed_find_label   db 'Find',0
ed_search_prompt db 'Find text (Ctrl+G for next)',0
ed_replace_prompt db 'Find text to replace',0
ed_with_prompt  db 'Replace selection with (empty deletes)',0
ed_no_match     db 'Text not found',0
ed_empty_query  db 'Enter a search term',0
ed_invalid      db 'Expected UTF-8 text without NUL bytes.',0
ed_log_copy     db 'ED copied',0
ed_log_match    db 'ED match',0
ed_log_replace  db 'ED replaced',0
ed_new_label    db 'New',0
ed_open_label   db 'Open',0
ed_save_label   db 'Save',0
ed_save_as_label db 'Save As',0
ed_up_label     db 'PgUp',0
ed_down_label   db 'PgDn',0
ed_untitled     db 'Untitled',0
ed_detached     db 'File changed - use Save As',0
ed_star         db '*',0
ed_bytes        db 'bytes',0
ed_ready        db 'UTF-8   /   LF',0
ed_modified     db 'Unsaved changes',0
ed_hint         db 'Shift Select   Ctrl+C/V Copy/Paste   Ctrl+R Replace',0
ed_open_prompt  db 'Open path (relative to Files or starting with /)',0
ed_save_prompt  db 'New path (relative to Files or starting with /)',0
ed_warning      db 'Discard unsaved changes?',0
ed_warning_hint db 'Y Discard   Esc Cancel',0
ed_discard      db 'Discard',0
ed_changed      db 'File changed or removed. Use Save As to keep your text.',0
ed_full         db 'Document exceeds MyFS3 capacity.',0
ed_no_memory    db 'Not enough memory. Text unchanged.',0
ed_is_folder    db 'Choose a text file instead of a folder.',0
ed_log_warning  db 'ED discard?',0
ed_log_saved    db 'ED saved',0
ed_log_opened   db 'ED opened',0
ed_log_error    db 'ED error',0
editor_dirty    db 0
ed_mode         db 0
ed_id           dd 0
ed_requested    dd 0
ed_base         dd 0
ed_stamp        dd 0
ed_requested_stamp dd 0
ed_base_stamp   dd 0
ed_pending      dd 0
ed_error        dd 0
ed_length       dd 0
ed_source_length dd 0
ed_pos          dd 0
ed_crc          dd 0
ed_anchor       dd 0
ed_low          dd 0
ed_high         dd 0
ed_char         dd 0
ed_row          dd 0
ed_col          dd 0
ed_top          dd 0
ed_left         dd 0
ed_empty        db 0
ed_data         dd ed_empty
ed_capacity     dd 0
ed_requested_crc dd 0
ed_cache        dd 0
ed_view_offset  dd 0
ed_view_row     dd 0
ed_cols         dd 52
ed_rows         dd 16
ed_footer       dd 256
ed_bottom       dd 250
ed_gutter       dd 42
ed_text_x       dd 52
ed_path_cols    dd 39
ed_size_x       dd 360
ed_bytes_x      dd 428
section .bss
ed_number       resb 11
ed_path         resb FS_PATH
ed_input        resb FS_PATH
ed_pattern      resb FS_PATH
section .text

%include "apps/file_picker_p4.asm"
