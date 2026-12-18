bits 64
; Files and the editor share a path-entry strip. Footer coordinates are
; distances from the client bottom at draw time, independent of resolution.
%macro APP_STATUS 4
    mov eax, %1
    mov ebx, [client_h]
    sub ebx, %2
    mov esi, %3
    mov edi, %4
    call draw_text
%endmacro
%macro APP_CHOICE 3
    mov eax, %1
    mov ebx, [client_h]
    sub ebx, 28
    mov ecx, %2
    mov esi, %3
    call draw_button
%endmacro

; ESI = label, EDI = input buffer, EDX = error message or zero.
path_prompt_draw:
    push rdi
    test edx, edx
    jz .label
    mov esi, edx
    mov edi, C_RED
    jmp .draw
.label:
    mov edi, C_INK
.draw:
    mov eax, 12
    mov ebx, [client_h]
    sub ebx, 44
    call draw_text
    add ebx, 16
    RECT 10, ebx, 310, 22, C_WHITE
    pop rsi
    mov ecx, 36
    call path_tail
    mov eax, 15
    mov ebx, [client_h]
    sub ebx, 23
    mov edi, C_INK
    call draw_text
    shl ecx, 3
    add eax, ecx
    mov ecx, 1
    mov edx, 12
    mov edi, C_ACCENT
    call fill_rect
    APP_CHOICE 328, 52, path_ok
    APP_CHOICE 386, 84, path_cancel
    ret

; ESI = text, ECX = width in characters. Return the visible suffix and length.
path_tail:
    push rcx
    call utf8_len
    pop rdi
    cmp ecx, edi
    jbe .done
    sub ecx, edi
.skip:
    call utf8_next
    loop .skip
    mov ecx, edi
.done:
    ret

; AL = CP866 keyboard character, EDI = mutable UTF-8 input of FS_PATH bytes.
path_key:
    mov esi, edi
.end:
    cmp byte [rdi], 0
    je .key
    inc edi
    jmp .end
.key:
    cmp al, 8
    jne .append
    cmp edi, esi
    je .done
    mov esi, edi
    call utf8_prev
    mov byte [rsi], 0
    ret
.append:
    cmp al, 32
    jb .done
    cmp al, 127
    je .done
    call key_utf8
    add esi, FS_PATH - 1
    test ah, ah
    jz .store
    dec esi
.store:
    cmp edi, esi
    jae .done
    stosb
    test ah, ah
    jz .nul
    mov al, ah
    stosb
.nul:
    mov byte [rdi], 0
.done:
    ret

; Translate a click on the strip to Enter or Esc. CF = outside both buttons.
path_click:
    ; EBX relative to the 48-pixel footer.
    cmp ebx, 20
    jb .miss
    cmp ebx, 42
    jae .miss
    cmp eax, 328
    jb .miss
    cmp eax, 380
    jb .ok
    cmp eax, 386
    jb .miss
    cmp eax, 470
    jae .miss
    mov eax, 27
    clc
    ret
.ok:
    mov eax, 13
    clc
    ret
.miss:
    stc
    ret

path_ok     db 'OK',0
path_cancel db 'Cancel',0

FILES_FILE equ 1
FILES_DIR equ 2
FILES_RENAME equ 3
FILES_COPY equ 4
FILES_MOVE equ 5
FILES_DELETE equ 6
FILES_SEARCH equ 7

; Rebuild only after a filesystem commit, navigation or changing the view.
files_refresh:
    mov eax, [fs_generation]
    cmp eax, [files_generation]
    jne files_rebuild
    mov eax, [files_cwd]
    cmp eax, [files_last_cwd]
    je .done
    mov byte [files_filter], 0
    jmp files_rebuild
.done:
    ret

files_rebuild:
    mov byte [files_popup], 0
    mov eax, [fs_generation]
    mov [files_generation], eax
    mov eax, [files_cwd]
    mov [files_last_cwd], eax
    mov edi, files_ids
    mov eax, 1
.scan:
    call fs_stat
    jc .next
    cmp edx, [files_cwd]
    jne .next
    call files_matches
    jc .next
    stosd
.next:
    inc eax
    cmp eax, FS_MAX
    jbe .scan
    sub edi, files_ids
    shr edi, 2
    mov [files_count], edi
    call files_sort
    mov eax, [files_selected]
    mov ecx, [files_count]
    jrcxz .select
    mov edi, files_ids
    repne scasd
    jne .select
    sub edi, files_ids + 4
    shr edi, 2
    mov [files_index], edi
.select:
    mov eax, [files_index]
    jmp files_select

; Exact UTF-8 substring, confined to the current directory.
files_matches:
    cmp byte [files_filter], 0
    je .ok
    mov ebx, esi
.start:
    mov esi, files_filter
    mov edx, ebx
.compare:
    cmp byte [rsi], 0
    je .ok
    cmp byte [rbx], 0
    je .miss
    mov cl, [rsi]
    inc esi
    cmp cl, [rbx]
    jne .advance
    inc ebx
    jmp .compare
.advance:
    mov ebx, edx
    inc ebx
    jmp .start
.miss:
    stc
    ret
.ok:
    clc
    ret

; Shell sort over zero-extended IDs. Comparing names requires a local copy because
; fs_stat's returned string is only valid until the next call.
files_sort:
    mov ebp, [files_count]
.gap:
    shr ebp, 1
    jz .done
    mov edi, ebp
.outer:
    mov ebx, edi
.inner:
    cmp ebx, ebp
    jb .advance
    mov esi, ebx
    sub esi, ebp
    shl esi, 2
    shl ebx, 2
    mov eax, [files_ids + rsi]
    mov edx, [files_ids + rbx]
    cmp byte [files_reverse], 0
    je .compare
    xchg eax, edx
.compare:
    call files_compare
    jbe .advance
    mov eax, [files_ids + rsi]
    xchg eax, [files_ids + rbx]
    mov [files_ids + rsi], eax
    shr ebx, 2
    sub ebx, ebp
    jmp .inner
.advance:
    inc edi
    cmp edi, [files_count]
    jb .outer
    jmp .gap
.done:
    ret

; EAX left, EDX right. Return unsigned compare flags, preserve registers.
files_compare:
    pusha
    push rdx
    call fs_stat
    mov [files_sort_kind], bl
    mov [files_sort_size], ecx
    mov edi, files_sort_name
    mov ecx, FS_NAME + 1
    rep movsb
    pop rax
    call fs_stat
    cmp byte [files_sort_by], 1
    jne .size
    cmp [files_sort_kind], bl
    jne .done
.size:
    cmp byte [files_sort_by], 2
    jne .name
    cmp [files_sort_size], ecx
    jne .done
.name:
    mov edi, esi
    mov esi, files_sort_name
.next:
    mov al, [rsi]
    cmp al, [rdi]
    jne .done
    inc esi
    inc edi
    test al, al
    jnz .next
.done:
    popa
    ret

; EAX = requested list index, signed. Keep the selected row on screen.
files_select:
    mov ebx, [files_count]
    test ebx, ebx
    jnz .clamp
    mov dword [files_selected], 0
    mov [files_top], ebx
    mov [files_index], ebx
    ret
.clamp:
    test eax, eax
    jns .positive
    xor eax, eax
.positive:
    cmp eax, ebx
    jb .index
    mov eax, ebx
    dec eax
.index:
    mov [files_index], eax
    mov esi, eax
    shl esi, 2
    mov edx, [files_ids + rsi]
    mov [files_selected], edx
    mov ecx, [files_top]
    cmp eax, ecx
    jb .top
    sub eax, [files_rows]
    inc eax
    cmp eax, ecx
    jg .top
    mov eax, ecx
.top:
    sub ebx, [files_rows]
    jns .limit
    xor ebx, ebx
.limit:
    cmp eax, ebx
    jbe .save
    mov eax, ebx
.save:
    mov [files_top], eax
    ret

; Keep the coordinates of the last layout for keyboard/mouse handling.
files_layout:
    mov eax, [client_w]
    cmp eax, [files_w]
    jne .resize
    mov edx, [client_h]
    cmp edx, [files_h]
    je .done
.resize:
    mov byte [files_popup], 0
    mov [files_w], eax
    lea ecx, [rax-30]
    mov [files_scroll_x], ecx
    lea ecx, [rax-186]
    mov [files_kind_x], ecx
    lea ecx, [rax-102]
    mov [files_bytes_x], ecx
    lea ecx, [rax-92]
    mov [files_search_x], ecx
    sub eax, 240
    shr eax, 3
    mov [files_name_cols], eax
    mov eax, [client_h]
    mov [files_h], eax
    sub eax, 48
    mov [files_footer], eax
    sub eax, 76
    xor edx, edx
    mov ecx, 18
    div ecx
    mov [files_rows], eax
    imul eax, 18
    add eax, 76
    mov [files_bottom], eax
    sub eax, 25
    mov [files_scroll_y], eax
    mov eax, [files_index]
    jmp files_select
.done:
    ret

files_draw:
    call files_layout
    call files_refresh
    RECT 0, 0, [client_w], [client_h], C_WHITE
    RECT 0, 0, [client_w], 55, C_PAPER
    BUTTON   8, 6, 36, files_up_label
    BUTTON  48, 6, 56, files_new_label
    BUTTON 108, 6, 70, files_dir_label
    BUTTON 182, 6, 48, files_open_label
    mov eax,[files_selected]
    call fs_entry
    jc .normal_buttons
    cmp byte [rbx+TR_FLAG],TR_FILE
    jne .normal_buttons
    BUTTON 234, 6, 62, files_restore_label
    BUTTON 404, 6, 68, files_purge_label
    jmp .common_buttons
.normal_buttons:
    BUTTON 234, 6, 62, files_rename_label
    BUTTON 404, 6, 68, files_delete_label
.common_buttons:
    BUTTON 300, 6, 48, files_copy_label
    BUTTON 352, 6, 48, files_move_label
    mov eax, [files_cwd]
    mov edi, files_path
    call fs_path
    mov esi, files_path
    mov ecx, [files_name_cols]
    add ecx, 14
    call path_tail
    mov eax, 12
    mov ebx, 36
    mov edi, C_ACCENT
    call draw_text
    TEXT [files_search_x], 36, files_search_label, C_ACCENT
    RECT 0, 55, [client_w], 20, C_LIGHT
    TEXT 40, 59, files_name_label, C_MUTED
    TEXT [files_kind_x], 59, files_kind_label, C_MUTED
    TEXT [files_bytes_x], 59, files_bytes_label, C_MUTED
    mov eax, 80
    cmp byte [files_sort_by], 0
    je .mark
    mov eax, [files_kind_x]
    add eax, 40
    cmp byte [files_sort_by], 1
    je .mark
    mov eax, [files_bytes_x]
    add eax, 48
.mark:
    mov dl, '^'
    cmp byte [files_reverse], 0
    je .arrow
    mov dl, 'v'
.arrow:
    mov edi, C_ACCENT
    call draw_char
    mov ebp, [files_top]
    mov ebx, 76
.row:
    cmp ebp, [files_count]
    jae .end
    cmp ebx, [files_bottom]
    jae .end
    cmp ebp, [files_index]
    jne .entry
    mov eax, 8
    mov ecx, [files_scroll_x]
    sub ecx, 12
    mov edx, 18
    mov edi, C_BLUE
    call fill_rect
.entry:
    mov esi, ebp
    shl esi, 2
    mov eax, [files_ids + rsi]
    push rbx
    call fs_stat
    mov dl, bl
    pop rbx
    jc .next
    add ebx, 3
    mov eax, 40
    mov edi, C_INK
    push rcx
    mov ecx, [files_name_cols]
    call draw_text_n
    pop rcx
    cmp dl, 2
    je .folder
    mov eax, ecx
    mov edi, files_number
    push rbx
    call decimal
    pop rbx
    mov eax, [files_bytes_x]
    mov esi, files_number
    mov edi, C_MUTED
    call draw_text
    mov esi, files_file_kind
    mov edi, C_MUTED
    mov eax, 19
    mov ecx, 9
    mov edx, 12
    call fill_rect
    inc eax
    inc ebx
    mov ecx, 7
    mov edx, 10
    mov edi, C_WHITE
    call fill_rect
    add ebx, 2
    inc eax
    mov ecx, 5
    mov edx, 1
    mov edi, C_MUTED
    call fill_rect
    add ebx, 3
    call fill_rect
    sub ebx, 6
    jmp .kind
.folder:
    mov esi, files_dir_kind
    mov edi, C_ACCENT
    mov eax, 16
    mov ecx, 7
    mov edx, 3
    call fill_rect
    add ebx, 2
    mov ecx, 15
    mov edx, 10
    call fill_rect
    sub ebx, 2
.kind:
    mov eax, [files_kind_x]
    call draw_text
    sub ebx, 3
.next:
    inc ebp
    add ebx, 18
    jmp .row
.end:
    cmp dword [files_count], 0
    jne .scroll
    cmp byte [files_filter], 0
    je .empty
    TEXT 96, 142, files_no_matches, C_MUTED
    jmp .footer
.empty:
    TEXT 96, 142, files_empty, C_MUTED
.scroll:
    mov ecx, [files_count]
    cmp ecx, [files_rows]
    jbe .footer
    BUTTON [files_scroll_x], 78, 24, files_prev
    BUTTON [files_scroll_x], [files_scroll_y], 24, files_next
.footer:
    RECT 0, [files_footer], [client_w], 48, C_LIGHT
    movzx ebx, byte [files_op]
    test ebx, ebx
    jz .idle
    cmp ebx, FILES_DELETE
    je .confirm
    shl ebx, 2
    mov esi, [files_prompts + rbx]
    mov edi, files_input
    mov edx, [files_error]
    jmp path_prompt_draw
.confirm:
    mov eax,[files_target]
    call fs_entry
    jc .ordinary_confirm
    cmp byte [rbx+FE_KIND],2
    je .dir_confirm
    cmp byte [rbx+TR_FLAG],TR_FILE
    je .purge_confirm
.ordinary_confirm:
    APP_STATUS 12, 42, files_delete_prompt, C_RED
    jmp .confirm_name
.dir_confirm:
    APP_STATUS 12, 42, files_dir_delete_prompt, C_RED
    jmp .confirm_name
.purge_confirm:
    APP_STATUS 12, 42, files_purge_prompt, C_RED
.confirm_name:
    mov esi, files_target_name
    mov ecx, 38
    call path_tail
    mov eax, 12
    mov ebx, [client_h]
    sub ebx, 24
    mov edi, C_INK
    call draw_text
    APP_CHOICE 328, 52, path_ok
    APP_CHOICE 386, 84, path_cancel
    ret
.idle:
    mov esi, [files_error]
    mov edi, C_RED
    test esi, esi
    jnz .status
    mov edi, C_INK
    mov eax, [files_selected]
    test eax, eax
    jz .keys
    call fs_stat
    jnc .status
.keys:
    mov esi, files_keys
.status:
    mov eax, 12
    mov ebx, [client_h]
    sub ebx, 40
    call draw_text
    cmp byte [files_filter], 0
    je .hint
    APP_STATUS 12, 22, files_clear_hint, C_ACCENT
    mov esi, files_filter
    mov eax, 200
    mov ecx, 32
    call draw_text_n
    jmp .popup
.hint:
    APP_STATUS 12, 22, files_hint, C_MUTED
.popup:
    cmp byte [files_popup], 0
    jne files_draw_popup
    ret

; Context menu coordinates are relative to the client area.
files_context:
    cmp byte [files_op], 0
    jne .done
    cmp ebx, 76
    jb .done
    cmp ebx, [files_bottom]
    jae .done
    mov ecx, [files_w]
    sub ecx, 142
    call clamp
    mov [files_menu_x], eax
    mov eax, ebx
    mov ecx, [files_h]
    sub ecx, 156
    call clamp
    mov [files_menu_y], eax
    call files_hit_row
    cmp eax, [files_count]
    jae .done
    call files_select
    mov byte [files_popup], 1
    LOG files_log_menu
.done:
    ret

files_draw_popup:
    mov eax, [files_menu_x]
    mov ebx, [files_menu_y]
    mov ecx, 140
    mov edx, 152
    mov edi, C_LINE
    call fill_rect
    inc eax
    inc ebx
    sub ecx, 2
    sub edx, 2
    mov edi, C_WHITE
    call fill_rect
    add eax, 10
    add ebx, 7
    mov edi, C_INK
    xor ebp, ebp
.next:
    mov esi, [files_menu + rbp]
    call draw_text
    add ebx, 25
    add ebp, 8
    cmp ebp, files_menu_end - files_menu
    jb .next
    ret

files_popup_click:
    mov byte [files_popup], 0
    sub eax, [files_menu_x]
    cmp eax, 140
    jae .done
    sub ebx, [files_menu_y]
    cmp ebx, 150
    jae .done
    mov eax, ebx
    xor edx, edx
    mov ecx, 25
    div ecx
    mov esi, [files_menu + rax*8 + 4]
    jmp rsi
.done:
    ret

files_hit_row:
    mov eax, ebx
    sub eax, 76
    xor edx, edx
    mov ecx, 18
    div ecx
    add eax, [files_top]
    ret

files_change_sort:
    cmp al, [files_sort_by]
    je .reverse
    mov [files_sort_by], al
    mov byte [files_reverse], 0
    jmp .sort
.reverse:
    xor byte [files_reverse], 1
.sort:
    LOG files_log_sort
    jmp files_rebuild

files_click:
    cmp byte [files_popup], 0
    jne files_popup_click
    cmp byte [files_op], 0
    je .normal
    sub ebx, [files_footer]
    call path_click
    jc .done
    jmp files_key
.normal:
    mov dword [files_error], 0
    cmp ebx, 6
    jb .done
    cmp ebx, 28
    jae .list
    mov esi, files_buttons
.button:
    cmp eax, [rsi]
    jb .done
    cmp eax, [rsi+4]
    jb .action
    add esi, 12
    cmp esi, files_buttons_end
    jb .button
    ret
.action:
    mov esi, [rsi+8]
    jmp rsi
.list:
    cmp ebx, 55
    jae .header
    add eax, 8
    cmp eax, [files_search_x]
    jae files_search
    ret
.header:
    cmp ebx, 76
    jae .rows
    mov edx, eax
    xor eax, eax
    add edx, 8
    cmp edx, [files_kind_x]
    jb files_change_sort
    inc eax
    cmp edx, [files_bytes_x]
    jb files_change_sort
    inc eax
    jmp files_change_sort
.rows:
    cmp ebx, [files_bottom]
    jae .done
    cmp eax, [files_scroll_x]
    jb .item
    mov ecx, [files_count]
    cmp ecx, [files_rows]
    jbe .done
    cmp ebx, 100
    jb files_previous
    cmp ebx, [files_scroll_y]
    jae files_next_row
    ret
.item:
    call files_hit_row
    cmp eax, [files_count]
    jae .done
    cmp eax, [files_index]
    je files_open
    jmp files_select
.done:
    ret

files_key:
    cmp byte [files_popup], 0
    je .process
    mov byte [files_popup], 0
    cmp al, 27
    jne .process
    ret
.process:
    mov dword [files_error], 0
    cmp byte [files_op], 0
    je .normal
    cmp al, 27
    je files_cancel
    cmp al, 13
    je files_accept
    cmp byte [files_op], FILES_DELETE
    jne .edit
    or al, 32
    cmp al, 'y'
    je files_accept
    cmp al, 'n'
    je files_cancel
    ret
.edit:
    mov edi, files_input
    jmp path_key
.normal:
    cmp al, 6
    je files_search
    cmp al, 27
    je files_clear_filter
    cmp ah, 0x47
    je .home
    cmp ah, 0x4F
    je .end
    cmp al, 13
    je files_open
    cmp al, 8
    je files_up
    cmp ah, 0x48
    je files_previous
    cmp ah, 0x50
    je files_next_row
    cmp ah, 0x49
    je .pgup
    cmp ah, 0x51
    je .pgdn
    cmp ah, 0x53
    je files_delete
    or al, 32
    cmp al, 't'
    je files_open_trash
    cmp al, 'u'
    je files_restore
    cmp al, 'n'
    je files_new
    cmp al, 'd'
    je files_dir
    cmp al, 'r'
    je files_rename
    cmp al, 'c'
    je files_copy
    cmp al, 'm'
    je files_move
    ret
.home:
    xor eax, eax
    jmp files_select
.end:
    mov eax, [files_count]
    jmp files_select
.pgup:
    mov eax, [files_index]
    sub eax, [files_rows]
    jmp files_select
.pgdn:
    mov eax, [files_index]
    add eax, [files_rows]
    jmp files_select

files_previous:
    mov eax, [files_index]
    dec eax
    jmp files_select

files_next_row:
    mov eax, [files_index]
    inc eax
    jmp files_select

files_up:
    mov eax, [files_cwd]
    test eax, eax
    jz .done
    call fs_stat
    jc files_failure
    mov [files_selected], eax
    mov [files_cwd], edx
    jmp files_refresh
.done:
    ret

files_open:
    mov eax, [files_selected]
    test eax, eax
    jz files_no_selection
    call fs_stat
    jc files_failure
    cmp bl, 2
    jne editor_open_id
    mov [files_cwd], eax
    mov dword [files_selected], 0
    mov dword [files_index], 0
    mov esi, files_log_dir
    call serial_log
    jmp files_refresh

files_search:
    mov al, FILES_SEARCH
    jmp files_begin
files_clear_filter:
    mov byte [files_filter], 0
    jmp files_rebuild
files_new:
    mov al, FILES_FILE
    jmp files_begin
files_dir:
    mov al, FILES_DIR
    jmp files_begin
files_open_trash:
    mov al,APP_FILES
    call window_open
    call files_cancel
    mov dword [files_error],0
    call fs_trash_root
    jc files_failure
    mov [files_cwd],eax
    mov byte [files_filter],0
    mov dword [files_selected],0
    mov dword [files_index],0
    LOG files_log_trash_open
    jmp files_rebuild
files_restore:
    mov eax,[files_selected]
    test eax,eax
    jz files_no_selection
    call fs_trash_restore
    jc files_failure
    LOG files_log_restored
    mov dword [files_selected],0
    jmp files_refresh
files_rename:
    mov eax,[files_selected]
    call fs_entry
    jc .ordinary
    cmp byte [rbx+TR_FLAG],TR_FILE
    je files_restore
.ordinary:
    mov al, FILES_RENAME
    jmp files_begin
files_copy:
    mov al, FILES_COPY
    jmp files_begin
files_move:
    mov al, FILES_MOVE
    jmp files_begin
files_delete:
    mov al, FILES_DELETE
files_begin:
    mov byte [files_input], 0
    mov [files_op], al
    cmp al, FILES_SEARCH
    je .done
    cmp al, FILES_DIR
    jbe .done
    mov eax, [files_selected]
    test eax, eax
    jz files_no_selection
    mov [files_target], eax
    call fs_stat
    jc files_failure
    mov eax, [rsi+48]
    mov [files_stamp], eax
    mov edi, files_target_name
    mov ecx, FS_NAME + 1
    rep movsb
.done:
    ret

files_no_selection:
    mov dword [files_error], files_select_hint
files_cancel:
    mov byte [files_popup], 0
    mov byte [files_op], 0
    ret

files_accept:
    movzx edx, byte [files_op]
    cmp dl, FILES_SEARCH
    jne .action
    mov esi, files_input
    mov edi, files_filter
    mov ecx, FS_PATH
    rep movsb
    call files_cancel
    LOG files_log_search
    jmp files_rebuild
.action:
    cmp dl, FILES_DIR
    ja .check
    mov eax, [files_cwd]
    mov esi, files_input
    call fs_create
    jc files_retry
    mov esi, files_log_created
    jmp .success
.check:
    ; A terminal command may have replaced or moved the file during the prompt.
    mov eax, [files_target]
    call fs_stat
    jc .changed
    cmp edx, [files_cwd]
    jne .changed
    mov edx, [rsi+48]
    cmp edx, [files_stamp]
    jne .changed
    mov edi, files_target_name
.compare:
    cmpsb
    jne .changed
    cmp byte [rdi-1], 0
    jne .compare
    cmp byte [files_op], FILES_DELETE
    je .delete
    mov edx, [files_cwd]
    mov esi, files_input
    cmp byte [files_op], FILES_COPY
    je .copy
    call fs_move
    jc files_retry
    mov esi, files_log_moved
    jmp .success
.copy:
    call fs_copy
    jc files_retry
    mov esi, files_log_copied
    jmp .success
.delete:
    call fs_entry
    jc files_failure
    cmp byte [rbx+FE_KIND],2
    je .permanent                    ; explicit empty-folder removal, as in Preview 4
    cmp byte [rbx+TR_FLAG],TR_FILE
    je .permanent                    ; prompt explicitly said permanent
    call fs_trash_put
    jc files_failure
    xor eax,eax
    mov esi,files_log_trashed
    jmp .success
.permanent:
    call fs_remove
    jc files_failure
    xor eax, eax
    mov esi, files_log_removed
.success:
    call serial_log
    mov [files_selected], eax
    mov byte [files_filter], 0
    call files_cancel
    jmp files_refresh
.changed:
    mov dword [files_error], files_changed
    jmp files_cancel

files_failure:
    call files_cancel
files_retry:
    mov esi, files_log_error
    call serial_log
    mov esi, [fs_error]
    mov [files_error], esi
    jmp serial_log

files_menu:
    dd files_open_label, files_open, files_rename_label, files_rename
    dd files_copy_label, files_copy, files_move_label, files_move
    dd files_delete_label, files_delete, files_search_label, files_search
files_menu_end:
files_buttons:
    dd 8,44,files_up, 48,104,files_new, 108,178,files_dir, 182,230,files_open
    dd 234,296,files_rename, 300,348,files_copy, 352,400,files_move, 404,472,files_delete
files_buttons_end:
files_prompts       dd 0,files_file_prompt,files_dir_prompt,files_rename_prompt
                    dd files_copy_prompt,files_move_prompt,0,files_search_prompt
files_up_label      db 'Up',0
files_new_label     db '+File',0
files_dir_label     db '+Folder',0
files_open_label    db 'Open',0
files_rename_label  db 'Rename',0
files_copy_label    db 'Copy',0
files_move_label    db 'Move',0
files_delete_label  db 'Remove',0
files_restore_label db 'Restore',0
files_purge_label db 'Purge',0
files_name_label    db 'Name',0
files_kind_label    db 'Kind',0
files_bytes_label   db 'Bytes',0
files_file_kind     db 'Text file',0
files_dir_kind      db 'Folder',0
files_empty         db 'Empty folder. Try +File or +Folder.',0
files_prev          db '^',0
files_next          db 'v',0
files_keys          db 'N File   D Folder   R Rename   T Trash   U Restore',0
files_hint          db 'Enter Open   Backspace Up   Ctrl+F Find   Click to sort',0
files_file_prompt   db 'New file name',0
files_dir_prompt    db 'New folder name',0
files_rename_prompt db 'New name',0
files_copy_prompt   db 'Copy to path, including the new name',0
files_move_prompt   db 'Move to path, including the new name',0
files_delete_prompt db 'Move this file to Trash? Enter confirms, Esc cancels.',0
files_purge_prompt db 'Permanently delete this trashed file? Enter / Esc',0
files_dir_delete_prompt db 'Permanently remove this empty folder? Enter / Esc',0
files_log_trashed db 'FILES removed from folder to Trash',0
files_log_restored db 'FILES restored from Trash',0
files_log_trash_open db 'FILES opened Trash',0
files_select_hint   db 'Select a file or folder first.',0
files_changed       db 'Item changed in another window. Try again.',0
files_log_dir       db 'FILES opened dir',0
files_log_created   db 'FILES created',0
files_log_moved     db 'FILES moved',0
files_log_copied    db 'FILES copied',0
files_log_removed   db 'FILES removed',0
files_log_error     db 'FILES error',0
files_search_label  db 'Find',0
files_search_prompt db 'Filter by name in this folder',0
files_no_matches    db 'No matches. Press Esc to clear the filter.',0
files_clear_hint    db 'Esc clears filter',0
files_log_menu      db 'FILES context',0
files_log_search    db 'FILES filter',0
files_log_sort      db 'FILES sorted',0
files_menu_x        dd 0
files_menu_y        dd 0
files_popup         db 0
files_w             dd 0
files_h             dd 0
files_rows          dd 10
files_footer        dd 256
files_bottom        dd 256
files_kind_x        dd 294
files_bytes_x       dd 378
files_search_x      dd 388
files_name_cols     dd 30
files_scroll_x      dd 450
files_scroll_y      dd 231
files_sort_by       db 0
files_reverse       db 0
files_sort_kind     db 0
files_sort_size     dd 0
files_generation    dd -1
files_last_cwd      dd -1
files_cwd           dd 0
files_selected      dd 0
files_target        dd 0
files_op            db 0
files_stamp         dd 0
files_index         dd 0
files_top           dd 0
files_count         dd 0
files_error         dd 0
section .bss
alignb 4
files_ids           resd FS_MAX
files_sort_name     resb FS_NAME+1
files_target_name   resb FS_NAME+1
files_number        resb 11
files_filter        resb FS_PATH
files_path          resb FS_PATH
files_input         resb FS_PATH
section .text
