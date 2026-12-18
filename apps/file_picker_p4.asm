; Native, document-modal chooser. Only the real writable MyFS3 namespace is shown.
; All selections are directory-local. IDs are rebuilt after commits, so a deleted
; and recreated object cannot be selected by a stale mouse double-click.
p4_remember_document_parent:
    pusha
    mov eax,[ed_id]
    call fs_stat
    jc .out
    mov [pk_remember],edx
    mov eax,edx
    test eax,eax
    jz .out
    call fs_stat
    jc .out
    mov eax,[rsi+48]
    mov [pk_remember_stamp],eax
.out:
    popa
    ret

p4_picker_init:
    mov byte [pk_confirm],0
    mov dword [pk_index],0
    mov dword [pk_top],0
    mov dword [pk_last],0
    mov dword [pk_generation],-1
    mov eax,[files_cwd]
    cmp dword [pk_remember],-1
    je p4_picker_dir
    mov eax,[pk_remember]
    test eax,eax
    jz p4_picker_dir
    call fs_stat
    jc .reset
    cmp bl,2
    jne .reset
    mov edx,[rsi+48]
    cmp edx,[pk_remember_stamp]
    je p4_picker_dir
.reset:
    mov eax,[files_cwd]
p4_picker_dir:
    mov [ed_base],eax
    mov [pk_remember],eax
    test eax,eax
    jz .ok
    call fs_stat
    jc editor_changed
    cmp bl,2
    jne editor_changed
    mov edx,[rsi+48]
    mov [ed_base_stamp],edx
    mov [pk_remember_stamp],edx
.ok:
    mov byte [ed_input],0
    mov dword [pk_index],0
    mov dword [pk_top],0
    mov dword [pk_last],0
    mov dword [pk_generation],-1
    ret

p4_picker_sync:
    mov eax,[fs_generation]
    cmp eax,[pk_generation]
    je .done
    mov [pk_generation],eax
    mov dword [pk_last],0
    mov eax,[ed_base]
    test eax,eax
    jz .scan
    call fs_stat
    jc editor_changed
    cmp bl,2
    jne editor_changed
    mov edx,[rsi+48]
    cmp edx,[ed_base_stamp]
    jne editor_changed
.scan:
    mov ebp,2                     ; directories first, then files, in creation-slot order
    mov edi,pk_ids
.pass:
    mov eax,1
.next:
    call fs_stat
    jc .skip
    cmp ebx,ebp
    jne .skip
    cmp edx,[ed_base]
    jne .skip
    stosd
.skip:
    inc eax
    cmp eax,FS_MAX
    jbe .next
    dec ebp
    jnz .pass
    sub edi,pk_ids
    shr edi,2
    mov [pk_count],edi
    mov eax,[pk_index]
    call p4_picker_select
.done:
    ret

p4_picker_select:
    cmp eax,0
    jge .positive
    xor eax,eax
.positive:
    mov ecx,[pk_count]
    test ecx,ecx
    jz .empty
    dec ecx
    cmp eax,ecx
    cmova eax,ecx
    mov [pk_index],eax
    cmp eax,[pk_top]
    jb .scroll
    sub eax,[pk_rows]
    inc eax
    cmp eax,[pk_top]
    jle .end
.scroll:
    mov [pk_top],eax
.end:
    ret
.empty:
    mov [pk_top],ecx
    mov [pk_index],ecx
    ret

p4_picker_draw:
    ; The chooser occupies only the editor's client area (never other apps).
    ; Buttons/rows use the same local coordinates for hit testing and rendering.
    RECT 0,0,[client_w],[client_h],C_PAPER
    RECT 0,0,[client_w],32,C_LIGHT
    mov esi,pk_open_title
    cmp byte [ed_mode],ED_OPEN
    je .title
    mov esi,pk_save_title
.title:
    mov eax,12
    mov ebx,10
    mov edi,C_INK
    call draw_ui_text
    BUTTON 10,39,50,pk_root
    BUTTON 64,39,40,pk_up
    mov eax,[ed_base]
    mov edi,ed_path
    call fs_path
    jc .no_path
    mov esi,ed_path
    mov ecx,[client_w]
    sub ecx,122
    shr ecx,3
    call path_tail
    mov eax,114
    mov ebx,45
    mov edi,C_INK
    call draw_ui_text
.no_path:
    mov eax,[client_h]
    sub eax,68
    mov [pk_field_y],eax
    sub eax,66
    xor edx,edx
    mov ecx,18
    div ecx
    mov [pk_rows],eax
    call p4_picker_sync
    mov eax,[pk_index]
    call p4_picker_select
    xor ebp,ebp
.loop:
    cmp ebp,[pk_rows]
    jae .field
    mov eax,[pk_top]
    add eax,ebp
    cmp eax,[pk_count]
    jae .end_list
    imul ebx,ebp,18
    add ebx,66
    mov [pk_y],ebx
    mov edi,C_WHITE
    cmp eax,[pk_index]
    jne .row
    mov edi,C_BLUE
.row:
    push rax
    mov eax,10
    mov ecx,[client_w]
    sub ecx,20
    mov edx,18
    call fill_rect
    pop rax
    mov eax,[pk_ids+rax*4]
    call fs_stat
    jc .field
    mov dl,bl
    mov edi,C_MUTED
    mov eax,17
    mov ebx,[pk_y]
    add ebx,3
    push rsi
    mov esi,pk_file
    cmp dl,2
    jne .kind
    mov esi,pk_folder
.kind:
    call draw_ui_text
    pop rsi
    mov eax,88
    mov edi,C_INK
    call draw_ui_text
    inc ebp
    jmp .loop
.end_list:
    cmp dword [pk_count],0
    jne .field
    UI_TEXT 18,74,pk_empty,C_MUTED
.field:
    mov ebx,[pk_field_y]
    mov eax,10
    mov ecx,[client_w]
    sub ecx,20
    mov edx,22
    mov edi,C_WHITE
    call fill_rect
    mov edi,C_MUTED
    mov esi,pk_name
    mov eax,15
    add ebx,5
    call draw_ui_text
    mov esi,ed_input
    mov ecx,[client_w]
    sub ecx,84
    shr ecx,3
    call path_tail
    mov eax,70
    mov edi,C_INK
    call draw_ui_text
    call ui_text_width
    add eax,ecx
    mov ecx,1
    mov edx,12
    mov edi,C_ACCENT
    call fill_rect
    mov ebx,[pk_field_y]
    add ebx,26
    cmp byte [pk_confirm],0
    je .ordinary_help
    mov esi,pk_replace_msg
    mov edi,C_RED
    jmp .help
.ordinary_help:
    mov esi,pk_help
    mov edi,C_MUTED
    mov eax,[ed_error]
    test eax,eax
    jz .help
    mov esi,eax
    mov edi,C_RED
.help:
    mov eax,10
    call draw_ui_text
    mov ebx,[client_h]
    sub ebx,24
    mov eax,10
    mov ecx,74
    mov esi,path_cancel
    call draw_button
    mov eax,[client_w]
    sub eax,92
    mov ecx,82
    mov esi,ed_open_label
    cmp byte [ed_mode],ED_OPEN
    je .action
    mov esi,ed_save_label
    cmp byte [pk_confirm],0
    je .action
    mov esi,pk_replace_label
.action:
    jmp draw_button

p4_picker_key:
    cmp al,27
    je editor_cancel
    cmp byte [pk_confirm],0
    je .normal
    cmp al,'y'
    je p4_overwrite
    ret
.normal:
    cmp al,13
    je p4_picker_accept
    cmp ah,0x48
    je .up
    cmp ah,0x50
    je .down
    cmp ah,0x49
    je .pgup
    cmp ah,0x51
    je .pgdn
    cmp al,8
    jne .type
    cmp byte [ed_input],0
    je p4_picker_parent
.type:
    mov edi,ed_input
    jmp path_key
.up:
    mov eax,[pk_index]
    dec eax
    jmp .select
.down:
    mov eax,[pk_index]
    inc eax
    jmp .select
.pgup:
    mov eax,[pk_index]
    sub eax,[pk_rows]
    jmp .select
.pgdn:
    mov eax,[pk_index]
    add eax,[pk_rows]
.select:
    mov byte [ed_input],0
    mov dword [pk_last],0
    jmp p4_picker_select

p4_picker_parent:
    mov eax,[ed_base]
    test eax,eax
    jz .done
    call fs_stat
    jc editor_changed
    mov eax,edx
    jmp p4_picker_dir
.done:
    ret

p4_picker_accept:
    ; Typed optional relative/absolute paths retain the same validation as the
    ; terminal editor entry point; a typed folder navigates rather than opening.
    call p4_picker_sync
    cmp byte [ed_mode],0
    je .done
    cmp byte [ed_input],0
    je .selected
    mov esi,ed_input
    mov eax,[ed_base]
    call fs_lookup
    jc editor_accept
    test eax,eax
    jz p4_picker_dir
    call fs_stat
    jc editor_failure
    cmp bl,2
    je p4_picker_dir
    jmp editor_accept
.selected:
    cmp dword [pk_count],0
    je .done
    mov eax,[pk_index]
    mov eax,[pk_ids+rax*4]
    push rax
    call fs_stat
    pop rax
    jc editor_failure
    cmp bl,2
    je p4_picker_dir
    cmp byte [ed_mode],ED_OPEN
    je editor_request
    mov edi,ed_input
.copy:
    lodsb
    stosb
    test al,al
    jnz .copy
    ; New name can be edited before trying to save. Existing files are never
    ; silently overwritten by Save As. Ctrl+S writes the already-open document.
.done:
    ret

p4_picker_click:
    cmp byte [pk_confirm],0
    je .normal
    cmp ebx,[pk_field_y]
    jb .done
    jmp .buttons
.normal:
    cmp ebx,39
    jb .done
    cmp ebx,61
    jae .rows
    cmp eax,10
    jb .done
    cmp eax,60
    jb .root
    cmp eax,64
    jb .done
    cmp eax,104
    jb p4_picker_parent
    ret
.root:
    xor eax,eax
    jmp p4_picker_dir
.rows:
    cmp ebx,66
    jb .done
    cmp ebx,[pk_field_y]
    jae .buttons
    cmp eax,10
    jb .done
    mov ecx,[win_w+APP_EDITOR*4]
    sub ecx,10
    cmp eax,ecx
    jae .done
    lea eax,[rbx-66]
    xor edx,edx
    mov ecx,18
    div ecx
    cmp eax,[pk_rows]
    jae .done
    add eax,[pk_top]
    cmp eax,[pk_count]
    jae .done
    call p4_picker_select
    mov eax,[pk_index]
    mov eax,[pk_ids+rax*4]
    xchg eax,[pk_last]
    mov edx,[ticks]
    xchg edx,[pk_tick]
    cmp eax,[pk_last]
    jne .single
    mov ecx,[ticks]
    sub ecx,edx
    cmp ecx,TIMER_HZ/2
    ja .single
    mov dword [pk_last],0
    mov byte [ed_input],0
    jmp p4_picker_accept
.single:
    mov byte [ed_input],0
    ret
.buttons:
    sub ebx,[pk_field_y]
    cmp ebx,44
    jb .done
    cmp ebx,66
    jae .done
    cmp eax,10
    jb .done
    cmp eax,84
    jb editor_cancel
    mov ecx,[win_w+APP_EDITOR*4]
    sub ecx,92
    sub eax,ecx
    cmp eax,82
    jae .done
    cmp byte [pk_confirm],0
    jne p4_overwrite
    jmp p4_picker_accept
.done:
    ret

p4_existing:
    cmp dword [fs_error],fs_msg_exists
    jne editor_failure
    mov eax,[ed_base]
    mov esi,ed_input
    call fs_lookup
    jc editor_failure
    mov [pk_target],eax
    call fs_stat
    jc editor_failure
    cmp bl,1
    jne editor_changed
    mov [pk_oldlen],ecx
    mov ecx,[rsi+48]
    mov [pk_birth],ecx
    movzx ecx,word [rsi+52]
    mov [pk_crc],ecx
    mov byte [pk_confirm],1
    LOG fs_msg_exists
    ret

p4_overwrite:
    mov byte [pk_confirm],0
    mov eax,[pk_target]
    call fs_stat
    jc editor_changed
    cmp bl,1
    jne editor_changed
    cmp ecx,[pk_oldlen]
    jne editor_changed
    mov edx,[rsi+48]
    cmp edx,[pk_birth]
    jne editor_changed
    movzx edx,word [rsi+52]
    cmp edx,[pk_crc]
    jne editor_changed
    ; A rename or move elsewhere between prompt and confirmation also vetoes.
    mov eax,[ed_base]
    mov esi,ed_input
    call fs_lookup
    jc editor_changed
    cmp eax,[pk_target]
    jne editor_changed
    mov esi,[ed_data]
    mov ecx,[ed_length]
    call fs_write
    jc editor_failure
    mov eax,[pk_target]
    mov [ed_id],eax
    jmp editor_saved

pk_confirm db 0
pk_target dd 0
pk_birth dd 0
pk_oldlen dd 0
pk_crc dd 0
pk_remember dd -1
pk_remember_stamp dd 0
pk_replace_msg db 'Already exists. Replace this file?  Y: yes   Esc: cancel',0
pk_replace_label db 'Replace',0
pk_name db 'Name:',0
pk_root db 'Root',0
pk_up db 'Up',0
pk_open_title db 'Open document',0
pk_save_title db 'Save document as',0
pk_empty db 'This folder is empty.',0
pk_folder db 'Folder',0
pk_file db 'File',0
pk_help db 'Up/Down: select   Enter: choose   Esc: cancel',0
pk_rows dd 6
pk_last dd 0
pk_generation dd -1
pk_index dd 0
pk_top dd 0
pk_count dd 0
pk_tick dd 0
pk_y dd 0
pk_field_y dd 236
section .bss
pk_ids resd FS_MAX
section .text
