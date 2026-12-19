; Справка и автодополнение читают те же записи, что и диспетчер.
term_cmd_help:
    cmp dword [term_argc], 0
    jne .filter
    mov esi, term_help_groups
    call term_puts
    mov byte [term_filter], 255
    jmp .list
.filter:
    mov ebx, term_filters
    xor edx, edx
.match:
    mov edi, [rbx]
    call term_equal
    je .group
    add ebx, 4
    inc edx
    cmp edx, 10
    jb .match
    call term_find
    jc term_no_command
    jmp term_describe
.group:
    mov [term_filter], dl
.list:
    mov ebx, term_commands
    mov byte [term_last_group], 255
.next:
    cmp dword [rbx], 0
    je .finish
    mov ebp, [rbx]
    mov dl, [rbp+OP_GROUP]
    mov al, [term_filter]
    cmp al, 255
    je .print
    cmp al, 5
    jae .origin
    cmp al, dl
    jne .skip
    jmp .print
.origin:
    sub al, 5
    mov cl, al
    mov al, 1
    shl al, cl
    test al, [rbx+4]
    jz .skip
.print:
    cmp dl, [term_last_group]
    je .name
    call term_newline
    mov dword [term_list_len], 0
    mov [term_last_group], dl
    movzx esi, dl
    mov esi, [abs term_filters+rsi*4]
    call term_puts
.name:
    lea esi, [rbx+NAME]
    call term_strlen
    add ecx, [term_list_len]
    add ecx, 2
    cmp ecx, [term_columns]
    lea ecx, [rcx-2]
    jb .fit
    call term_newline
    call term_strlen
.fit:
    inc ecx
    mov [term_list_len], ecx
    call term_append
    mov al, ' '
    call term_emit
.skip:
    call term_next
    jmp .next
.finish:
    mov dword [term_list_len], 0
    call term_newline
    mov esi, term_help_hint
    jmp term_puts

term_describe:
    mov ebp, [rbx]
    lea esi, [rbx+NAME]
    call term_append
    mov al, ' '
    call term_emit
    lea esi, [rbp+OP_SYNTAX]
    call term_puts
    call term_strlen
    add esi, ecx
    inc esi
    call term_puts
    movzx esi, byte [rbp+OP_GROUP]
    mov esi, [abs term_filters+rsi*4]
    call term_append
    mov al, ':'
    call term_emit
    mov edi, 20
    mov dl, 1
.loop:
    test [rbx+4], dl
    jz .skip
    mov al, ' '
    call term_emit
    mov esi, [abs term_filters+rdi]
    call term_append
.skip:
    add edi, 4
    shl dl, 1
    cmp edi, 40
    jb .loop
    jmp term_newline

term_cmd_which:
    call term_find
    jnc .show
    call term_alias_find
    jc sh_which
    mov ebx, [rbx]
.show:
    mov esi, term_builtin
    call term_append
    lea esi, [rbx+NAME]
    jmp term_puts

term_cmd_reset:
    call term_cmd_forget
term_cmd_clear:
    mov dword [term_row_count], 0
    mov dword [term_tail], 0
    ret
term_cmd_forget:
    mov dword [term_hist_count], 0
    mov dword [term_hist_first], 0
    ret
term_cmd_fc:
    mov edi, term_l_flag
    call term_equal
    jne term_usage
    mov dword [term_arg1], term_blank
term_cmd_history:
    xor ebp, ebp
.next:
    cmp ebp, [term_hist_count]
    jae .done
    mov eax, ebp
    mov edi, term_path_temp
    call term_hist_read
    mov esi, term_path_temp
    mov edi, [term_arg1]
    call term_contains
    jc .skip
    call term_puts
.skip:
    inc ebp
    jmp .next
.done:
    ret

; Сессионные таблицы имеют одинаковую структуру. Первые четыре байта — указатель
; на зарегистрированную команду или на значение переменной, ноль = свободно.
term_alias_find:
    mov ebx, term_aliases
    jmp term_table_find
term_env_find:
    mov ebx, term_env
term_table_find:
    xor edx, edx
    mov ebp, TERM_SLOTS
.next:
    cmp dword [rbx], 0
    jne .used
    mov edx, ebx
    jmp .skip
.used:
    lea edi, [rbx+4]
    call term_equal
    je .found
.skip:
    add ebx, TERM_SLOT_SIZE
    dec ebp
    jnz .next
    mov ebx, edx
    stc
    ret
.found:
    clc
    ret

term_cmd_alias:
    cmp dword [term_argc], 0
    je term_cmd_aliases
    cmp dword [term_argc], 2
    jne term_usage
term_cmd_set_alias:
    call term_find
    jnc term_usage
    mov esi, [term_arg2]
    call term_find
    jc term_no_command
    push rbx
    mov esi, [term_arg1]
    call term_alias_find
    pop rdx
    jmp term_bind

term_cmd_set:
    cmp dword [term_argc], 0
    je term_cmd_env
    cmp dword [term_argc], 2
    jne term_usage
    mov esi, [term_arg2]
    call term_strlen
    cmp ecx, TERM_SLOT_SIZE-20
    jae term_usage
    mov esi, [term_arg1]
    call term_env_find
    lea edx, [rbx+20]
    call term_bind
    cmp byte [term_failed], 0
    jne .done
    mov edi, edx
    mov esi, [term_arg2]
    jmp append_string
.done:
    ret
term_bind:
    test ebx, ebx
    jz .full
    call term_strlen
    cmp ecx, 15
    ja term_usage
    test ecx, ecx
    jz .bad
    mov edi, esi
.validate:
    cmp byte [rdi], ' '
    jbe .bad
    cmp byte [rdi], '='
    je .bad
    inc edi
    dec ecx
    jnz .validate
    mov [rbx], edx
    lea edi, [rbx+4]
    jmp append_string
.bad:
    jmp term_usage
.full:
    mov esi, term_table_full
    jmp term_error
term_cmd_unalias:
    call term_alias_find
    jmp term_unbind
term_cmd_unset:
    call term_env_find
term_unbind:
    jc term_binding_error
    mov dword [rbx], 0
    ret
term_cmd_printenv:
    cmp dword [term_argc], 0
    je term_cmd_env
    call term_env_find
    jc term_binding_error
    mov esi, [rbx]
    jmp term_puts
term_binding_error:
    mov esi, term_not_bound
    jmp term_error
term_cmd_env:
    mov ebx, term_env
    jmp term_table_list
term_cmd_aliases:
    mov ebx, term_aliases
term_table_list:
    mov ecx, TERM_SLOTS
.next:
    cmp dword [rbx], 0
    je .skip
    lea esi, [rbx+4]
    call term_append
    mov al, '='
    call term_emit
    mov esi, [rbx]
    cmp ebx, term_env
    jae .value
    add esi, NAME
.value:
    call term_puts
.skip:
    add ebx, TERM_SLOT_SIZE
    dec ecx
    jnz .next
    ret

term_cmd_exit:
    mov eax, APP_TERM
    jmp window_close

; Общие операции с файловой системой.
term_lookup:
    mov eax, [term_cwd]
    jmp fs_lookup
term_optional:
    mov eax, [term_cwd]
    cmp byte [rsi], 0
    je .done
    jmp fs_lookup
.done:
    clc
    ret

term_cmd_pwd:
    mov eax, [term_cwd]
    jmp term_show_path
term_cmd_resolve:
    call term_lookup
    jc term_fs_error
term_show_path:
    mov edi, term_path
    call fs_path
    jc term_fs_error
    mov esi, edi
    jmp term_puts

term_cmd_cd:
    cmp dword [term_argc], 0
    jne .path
    mov esi, term_root
.path:
    call term_lookup
    jc term_fs_error
    call fs_stat
    jc term_fs_error
    cmp bl, 2
    jne term_not_dir
    mov [term_cwd], eax
    ret
term_cmd_ls:
    call sh_volume_path
    jnz sh_volume_ls
    call vfs_path
    test al,al
    jnz vfs_list_user
    call term_optional
    jc term_fs_error
    call fs_stat
    jc term_fs_error
    cmp bl, 2
    jne term_not_dir
    mov ebp, eax
    xor edi, edi
    mov eax, 1
.next:
    call fs_stat
    jc .skip
    cmp edx, ebp
    jne .skip
    inc edi
    call term_append
    mov esi, term_root
    cmp bl, 2
    je .print
    mov esi, term_space
    call term_append
    call term_num
    mov esi, term_bytes
.print:
    call term_puts
.skip:
    inc eax
    cmp eax, FS_MAX
    jbe .next
    test edi, edi
    jnz .done
    mov esi, term_empty
    jmp term_puts
.done:
    ret

term_cmd_find:
    mov byte [term_walk_kind], 1
    cmp dword [term_argc], 2
    jb term_walk
    jne .three
    mov edi, esi
    mov dword [term_arg1], term_blank
    mov esi, [term_arg2]
    mov [term_arg3], esi
    mov esi, edi
    jmp .flag
.three:
    mov esi, [term_arg2]
.flag:
    mov edi, term_name_flag
    call term_equal
    jne term_usage
    mov byte [term_walk_kind], 2
    mov esi, [term_arg1]
    jmp term_walk
term_cmd_mdfind:
    mov byte [term_walk_kind], 3
    mov [term_arg3], esi
    mov esi, term_root
    jmp term_walk
term_cmd_tree:
    mov byte [term_walk_kind], 1
    jmp term_walk
term_cmd_du:
    mov byte [term_walk_kind], 0
term_walk:
    call term_optional
    jc term_fs_error
    mov [term_top_id], eax
    mov dword [term_total], 0
    mov edi, term_path
    call fs_path
    jc term_fs_error
    mov eax, 1
.loop:
    call fs_stat
    jc .next
    mov edi, [term_arg3]
    cmp byte [term_walk_kind], 3
    jne .exact
    call term_contains
    jc .next
    jmp .path
.exact:
    cmp byte [term_walk_kind], 2
    jne .path
    push rcx
    call term_bytes_equal
    pop rcx
    jne .next
.path:
    mov edi, term_path_temp
    call fs_path
    jc term_fs_error
    cmp dword [term_top_id], 0
    je .inside
    cmp eax, [term_top_id]
    je .inside
    mov esi, term_path
.prefix:
    cmp byte [rsi], 0
    je .slash
    cmpsb
    je .prefix
    jmp .next
.slash:
    cmp byte [rdi], '/'
    jne .next
.inside:
    cmp byte [term_walk_kind], 0
    jne .print
    add [term_total], ecx
    jmp .next
.print:
    mov esi, term_path_temp
    call term_puts
.next:
    inc eax
    cmp eax, FS_MAX
    jbe .loop
    cmp byte [term_walk_kind], 0
    jne .done
    mov ecx, [term_total]
    call term_num
    mov esi, term_bytes
    jmp term_puts
.done:
    ret

; ZF=1 при точном совпадении байтов двух ASCIIZ строк.
term_bytes_equal:
    push rsi
    push rdi
.next:
    cmpsb
    jne .done
    cmp byte [rsi-1], 0
    jne .next
.done:
    pop rdi
    pop rsi
    ret

term_cmd_mkdir:
    mov dl, 2
    jmp term_create
term_cmd_new:
    mov dl, 1
    cmp dword [term_argc], 1
    je term_create
    cmp dword [term_argc], 3
    jne term_usage
    mov esi, [term_arg2]
    mov edi, term_item_flag
    call term_equal
    jne term_usage
    mov esi, [term_arg3]
    mov edi, term_folder_word
    call term_equal
    je .folder
    mov edi, term_file_word
    call term_equal
    jne term_usage
    jmp .file
.folder:
    mov dl, 2
.file:
    mov esi, [term_arg1]
    jmp term_create
term_cmd_touch:
    call term_lookup
    jc .create
    call fs_stat
    jc term_fs_error
    cmp bl, 1
    jne term_is_dir
    ret
.create:
    mov dl, 1
term_create:
    mov eax, [term_cwd]
    call fs_create
    jmp term_fs_result

term_cmd_del:
    mov edi, 1
    jmp term_remove
term_cmd_rmdir:
    mov edi, 2
    jmp term_remove
term_cmd_rm:
    cmp dword [term_argc],1
    je .regular
    push rdi
    mov edi,tr_arg_put
    call term_equal
    je .put
    mov edi,tr_arg_restore
    call term_equal
    jne .usage
    mov ebp,fs_trash_restore
    jmp .target
.put:
    mov ebp,fs_trash_put
.target:
    pop rdi
    mov esi,[term_arg2]
    call vfs_path
    test al,al
    jnz .external
    call term_lookup
    jc term_fs_error
    call rbp
    jmp term_fs_result
.usage:
    pop rdi
    jmp term_usage
.external:
    mov esi,tr_arg_external
    jmp term_error
tr_arg_put db '--trash',0
tr_arg_restore db '--restore',0
tr_arg_external db 'Trash requires a file on sys:/ (MyFS3).',0
term_cmd_rm.regular:
    xor edi, edi
term_remove:
    call term_lookup
    jc term_fs_error
    call fs_stat
    jc term_fs_error
    test edi, edi
    jz .remove
    movzx ebx, bl
    cmp ebx, edi
    je .remove
    cmp edi, 2
    je term_not_dir
    jmp term_is_dir
.remove:
    call fs_remove
    jmp term_fs_result

term_cmd_cp:
    push rsi
    mov esi,edi
    call sh_volume_path
    pop rsi
    jnz sh_volume_copy
    mov ebx, fs_copy
    jmp term_transfer
term_cmd_mv:
    mov ebx, fs_move
term_transfer:
    call term_lookup
    jc term_fs_error
    mov edx, [term_cwd]
    mov esi, edi
    call rbx
    jmp term_fs_result

term_cmd_set_content:
    mov dl, 2
    jmp term_write_text
term_cmd_add_content:
    mov dl, 3
term_write_text:
    mov esi, [term_arg2]
    call term_strlen
    mov edi, term_scratch
    rep movsb
    mov ecx, edi
    sub ecx, term_scratch
    mov esi, [term_arg1]
    mov al, dl
; AL=2 заменить, AL=3 добавить. ESI — путь. ECX — длина в term_scratch.
term_store:
    mov [term_store_mode], al
    call sh_volume_path
    jnz sh_volume_store
    call term_lookup
    jc .new
    mov esi, term_scratch
    cmp byte [term_store_mode], 3
    je .append
    call fs_write
    jmp term_fs_result
.append:
    call fs_append
    jmp term_fs_result
.new:
    mov eax, [term_cwd]
    mov edi, term_scratch
    call fs_save_new
    jmp term_fs_result
term_cmd_clear_content:
    call term_lookup
    jc term_fs_error
    xor ecx, ecx
    mov esi, term_scratch
    call fs_write
    jmp term_fs_result
term_cmd_stat:
    call sh_volume_path
    jnz sh_volume_stat
    call vfs_path
    test al,al
    jnz p3_stat
    call term_lookup
    jc term_fs_error
    push rax
    call term_show_path
    pop rax
    jmp term_kind
term_cmd_file:
    call sh_volume_path
    jnz sh_volume_stat
    call vfs_path
    test al,al
    jnz vfs_file_user
    call term_lookup
    jc term_fs_error
term_kind:
    call fs_stat
    jc term_fs_error
    mov esi, term_folder_word
    cmp bl, 2
    je term_puts
    mov esi, term_file_word
    call term_append
    mov esi, term_space
    call term_append
    call term_num
    mov esi, term_bytes
    jmp term_puts
term_cmd_exists:
    call term_lookup
    mov esi, term_false
    jc term_puts
    mov esi, term_true
    jmp term_puts
term_cmd_dir:
    mov dl, 1
    jmp term_component
term_cmd_base:
    xor dl, dl
term_component:
    call term_strlen
    test ecx, ecx
    jz .invalid
    mov edi, esi
    add edi, ecx
.trim:
    cmp byte [rdi-1], '/'
    jne .search
    dec edi
    cmp edi, esi
    je .root
    mov byte [rdi], 0
    jmp .trim
.search:
    cmp edi, esi
    je .plain
    dec edi
    cmp byte [rdi], '/'
    jne .search
    test dl, dl
    jnz .parent
    lea esi, [rdi+1]
    jmp term_puts
.parent:
    cmp edi, esi
    je .root
    mov byte [rdi], 0
    jmp term_puts
.plain:
    test dl, dl
    jz term_puts
    mov esi, term_dot
    jmp term_puts
.root:
    mov esi, term_root
    jmp term_puts
.invalid:
    jmp term_usage

term_cmd_open:
    call term_lookup
    jc term_fs_error
    call fs_stat
    jc term_fs_error
    cmp bl, 1
    jne term_is_dir
    jmp editor_open_id

; Поточное чтение не зависит от размера буфера редактора.
term_cmd_cat:
    mov dword [term_file_arg], 0
.file:
    mov ebx, [term_file_arg]
    mov esi, [abs term_arg1+rbx]
    call sh_volume_path
    jz .legacy
    call sh_volume_cat
    jc term_error
    jmp .next
.legacy:
    call vfs_path
    test al,al
    jz .system_file
    call vfs_cat_user
    jc term_error
    jmp .next
.system_file:
    call term_lookup
    jc term_fs_error
    mov [term_file_id], eax
    mov dword [term_sector], 0
.read:
    mov edx, dword [term_sector]
    shl edx, 9
    mov eax, [term_file_id]
    mov edi, term_scratch
    call fs_read_chunk
    jc term_fs_error
    mov ecx, eax
    test ecx, ecx
    jz .next
    mov esi, term_scratch
.data:
    lodsb
    call term_emit
    dec ecx
    jnz .data
    inc dword [term_sector]
    cmp esi, term_scratch+512
    je .read
.next:
    add dword [term_file_arg], 4
    mov eax, [term_argc]
    shl eax, 2
    cmp [term_file_arg], eax
    jb .file
    ret

term_cmd_page:
    mov eax, [term_tail]
    mov [term_page_start], eax
    call term_cmd_cat
    cmp dword [term_row_size], 0
    je .rows
    call term_newline
.rows:
    mov eax, [term_tail]
    sub eax, [term_page_start]
    and eax, TERM_LOG_MASK
    shr eax, TERM_LOG_SHIFT
    sub eax, [term_rows]
    jbe .done
    mov [term_scroll], eax
.done:
    ret

term_cmd_version:
    mov esi, sys_version
    jmp term_puts
term_cmd_uname:
    mov edi, term_all_flag
    call term_equal
    je term_cmd_sys
    mov edi, term_machine_flag
    call term_equal
    je .machine
    cmp dword [term_argc], 0
    je .name
    mov edi, term_system_flag
    call term_equal
    jne term_usage
.name:
    mov esi, term_os
    jmp term_puts
.machine:
    mov esi, term_arch
    jmp term_puts
term_cmd_sys:
    call term_cmd_version
    call term_cmd_cpu
    call term_cmd_mem
    mov esi, sys_kernel
    call term_puts
    jmp term_cmd_uptime
term_cmd_cpu:
    mov esi, sys_cpu
    call term_puts
    mov esi, sys_features
    jmp term_puts
term_cmd_mem:
    mov esi, sys_memory
    call term_puts
    mov ecx, 10
    jmp term_memory
term_cmd_uptime:
    mov esi, sys_uptime
    jmp term_puts
term_cmd_date:
    mov esi, sys_date
    call term_append
    mov al, ' '
    call term_emit
term_cmd_time:
    mov esi, clock_text
    jmp term_puts
; time_linux выполняет оставшиеся аргументы как вложенную команду.
; Каждое вложение уменьшает argc, отметка времени хранится на стеке.
term_cmd_elapsed:
    mov esi, term_arg1
    mov edi, term_argv
    mov ecx, [term_argc]
    inc ecx
    rep movsd
    dec dword [term_argc]
    call read_ticks
    push rax
    call term_execute
    call read_ticks
    pop rcx
    sub rax, rcx
    cmp byte [term_failed], 0
    jne .done
    mov rcx, rax
    cmp dword [term_row_size], 0
    je .print
    call term_newline
.print:
    mov esi, term_elapsed_msg
    call term_append
    call term_num
    mov esi, term_ticks_msg
    call term_puts
.done:
    ret
term_cmd_df:
    mov ecx, [fs_free_bytes]
    call term_num
    mov esi, term_free_msg
    call term_append
    mov ecx, dword [fs_free_slots]
    call term_num
    mov esi, term_slots_msg
    jmp term_puts
term_cmd_fsck:
    call fs_check
    jc term_fs_error
    mov esi, term_fs_ok
    jmp term_puts
term_cmd_sleep:
    call term_parse_num
    jc term_usage
    cmp eax, 10
    ja term_usage
    test eax, eax
    jz .done
    ; Start between two PIT ticks. One extra tick guarantees a full second.
    imul eax, TIMER_HZ
    inc eax
    mov [term_deadline], rax
    call read_ticks
    mov [term_sleep_start], rax
.wait:
    call read_ticks
    sub rax, [term_sleep_start]
    cmp rax, [term_deadline]
    jae .done
    sti
    hlt
    call timer_poll
    jmp .wait
.done:
    ret
term_cmd_shutdown:
    mov edi, term_restart_flag
    call term_equal
    je term_cmd_reboot
    mov edi, term_win_restart
    call term_equal
    je term_cmd_reboot
    mov edi, term_stop_flag
    call term_bytes_equal
    jne term_usage
term_cmd_halt:
    jmp sys_halt
term_cmd_reboot:
    jmp sys_reboot

; Преобразование целого без знака с проверкой диапазона 0..65535.
term_parse_num:
    xor eax, eax
    cmp byte [rsi], 0
    je .bad
.next:
    movzx edx, byte [rsi]
    inc esi
    test dl, dl
    jz .ok
    sub dl, '0'
    cmp dl, 9
    ja .bad
    imul eax, 10
    add eax, edx
    cmp eax, 65535
    jbe .next
.bad:
    stc
    ret
.ok:
    clc
    ret
term_num:
    ; RCX carries a full 64-bit counter. The formatter terminates with NUL.
    pusha
    mov rax, rcx
    mov edi, term_number
    call decimal64
    mov esi, term_number
    call term_append
    popa
    ret

term_filters dd term_sh, term_files, term_text, term_info, term_system
             dd term_linux, term_mac, term_cmd, term_ps, term_myos
term_sh db 'Shell',0
term_files db 'Files',0
term_text db 'Text',0
term_info db 'Info',0
term_system db 'System',0
term_linux db 'Linux',0
term_mac db 'macOS',0
term_cmd db 'CMD',0
term_ps db 'PowerShell',0
term_myos db 'MyOS',0
term_help_groups db 'help Shell Files Text Info System (pick one)',10
                 db 'Sources: Linux macOS CMD PowerShell MyOS',0
term_help_hint db 'help NAME   Tab complete   Ctrl+R search   PgUp/PgDn',0
term_builtin db 'Built-in: ',0
term_table_full db 'Session table full.',0
term_not_bound db 'Name not defined.',0
term_folder_word db 'Directory',0
term_file_word db 'File',0
term_name_flag db '-name',0
term_item_flag db '-ItemType',0
term_all_flag db '-a',0
term_machine_flag db '-m',0
term_system_flag db '-s',0
term_restart_flag db '-r',0
term_win_restart db '/r',0
term_stop_flag db '-H',0
term_l_flag db '-l',0
term_true db 'True',0
term_false db 'False',0
term_dot db '.',0
term_os db 'MyOS',0
term_arch db 'x86-64',0
term_free_msg db ' B free, ',0
term_slots_msg db ' slots free',0
term_fs_ok db 'MyFS3: OK',0
term_elapsed_msg db 'Elapsed: ',0
term_ticks_msg db ' PIT ticks',0
term_number times 21 db 0
term_path_temp times TERM_INPUT db 0
term_walk_kind db 0
term_store_mode db 0
term_last_group db 0
term_list_len dd 0
term_filter db 0
term_top_id dd 0
term_total dd 0
term_sector dd 0
term_file_arg dd 0
term_file_id dd 0
term_page_start dd 0
term_deadline dq 0
term_sleep_start dq 0
TERM_SLOTS equ 6
TERM_SLOT_SIZE equ 66
term_aliases times TERM_SLOTS * TERM_SLOT_SIZE db 0
term_env times TERM_SLOTS * TERM_SLOT_SIZE db 0

%include "apps/terminal/kernel_threads.asm"

%include "fs/vfs_terminal.asm"
