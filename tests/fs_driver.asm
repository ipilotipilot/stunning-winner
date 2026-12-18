; FS_TEST only. The production x86-64 kernel calls this after fs_init.
; Boot and I/O paths are the same as those of the delivered system.
fs_test:
    cmp byte [ata_present], 1
    jne fs_test_problem
    cmp dword [ata_sectors], 4096
    jb fs_test_fail
    ; A programming error must never write the system area.
    mov ah, 3
    mov ebx, fs_test_buffer
    mov edx, 159
    mov ecx, 1
    call disk_io
    jnc fs_test_fail
    mov edx, 2879
    mov ecx, 2
    call disk_io
    jnc fs_test_fail
    mov ecx, 1
    mov ebx, -256
    call disk_io
    jnc fs_test_fail
    call TEST_SCENARIO
    mov esi, fs_test_passed
    jmp fs_test_finish
fs_test_problem:
    mov esi, [fs_error]
    call serial_log
fs_test_fail:
    mov esi, fs_test_failed
fs_test_finish:
    call serial_log
.stop:
    cli
    hlt
    jmp .stop

%macro require_success 1
    call %1
    jc fs_test_problem
%endmacro

; Проверка 256-го ID, повторного использования слота и пути в UTF-8.
fs_test_slots:
    mov ebp, 1
.next:
    xor eax, eax
    mov esi, fs_test_numbered_name
    mov dl, 1
    require_success fs_create
    cmp eax, ebp
    jne fs_test_fail
    inc byte [fs_test_digits+2]
    cmp byte [fs_test_digits+2], '9'
    jbe .done
    mov byte [fs_test_digits+2], '0'
    inc byte [fs_test_digits+1]
    cmp byte [fs_test_digits+1], '9'
    jbe .done
    mov byte [fs_test_digits+1], '0'
    inc byte [fs_test_digits]
.done:
    inc ebp
    cmp ebp, FS_MAX
    jbe .next
    cmp dword [fs_free_slots], 0
    jne fs_test_fail
    xor eax, eax
    mov esi, fs_test_numbered_name
    mov dl, 1
    call fs_create
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_full
    jne fs_test_fail
    mov eax, 256
    mov esi, fs_test_payload
    mov ecx, FS_CAP
    require_success fs_write
    require_success fs_init
    require_success fs_check
    mov eax, 256
    require_success fs_stat
    cmp ecx, FS_CAP
    jne fs_test_fail
    mov eax, 255
    require_success fs_remove
    xor eax, eax
    mov esi, fs_test_russian
    mov dl, 2
    require_success fs_create
    cmp eax, 255
    jne fs_test_fail
    mov eax, 256
    mov edx, 255
    mov esi, fs_test_leaf
    require_success fs_move
    require_success fs_init
    require_success fs_check
    mov eax, 255
    mov esi, fs_test_leaf
    require_success fs_lookup
    cmp eax, 256
    jne fs_test_fail
    ret

; Растим один файл до всего доступного пространства данных.
fs_test_capacity:
    xor eax, eax
    mov esi, fs_test_numbered_name
    mov dl, 1
    require_success fs_create
    mov ebp, FS_CLUSTERS * 512 / FS_CAP
.next:
    mov eax, 1
    mov esi, fs_test_payload
    mov ecx, FS_CAP
    require_success fs_append
    dec ebp
    jnz .next
    mov eax, 1
    mov ecx, (FS_CLUSTERS * 512) % FS_CAP
    require_success fs_append
    cmp dword [fs_free_bytes], 0
    jne fs_test_fail
    mov eax, 1
    mov ecx, 1
    call fs_append
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_full
    jne fs_test_fail
    mov eax, 1
    mov ecx, 512
    call fs_write
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_full
    jne fs_test_fail
    require_success fs_init
    require_success fs_check
    mov eax, 1
    require_success fs_stat
    cmp ecx, FS_CLUSTERS * 512
    jne fs_test_fail
    ret

; Исходный том содержит /work/note.txt. Проверяем произвольные байты,
; включая NUL, короткий хвост после дописывания и копирование дерева.
fs_test_stream:
    xor eax, eax
    mov esi, fs_test_old_name
    require_success fs_lookup
    mov ebp, eax
    mov esi, fs_test_hello
    mov ecx, 5
    require_success fs_append
    mov eax, ebp
    require_success fs_append
    mov eax, ebp
    mov ecx, FS_CAP
    mov esi, fs_test_payload
    require_success fs_append
    mov eax, ebp
    mov edi, fs_test_buffer
    call fs_read
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_size
    jne fs_test_fail
    xor edx, edx
.next:
    mov eax, ebp
    require_success fs_read_chunk
    test eax, eax
    jz .copy
    add edx, eax
    jmp .next
.copy:
    cmp edx, 65536 + 10 + FS_CAP
    jne fs_test_fail
    xor eax, eax
    mov esi, fs_test_src_dir
    require_success fs_lookup
    xor edx, edx
    mov esi, fs_test_copy_dir
    require_success fs_copy
    require_success fs_init
    require_success fs_check
    ret

fs_test_legacy:
    require_success fs_check
    xor eax, eax
    mov esi, fs_test_old_name
    require_success fs_lookup
    mov edi, fs_test_buffer
    require_success fs_read
    cmp eax, 8
    jne fs_test_fail
    cmp dword [fs_test_buffer], 'test'
    jne fs_test_fail
    cmp dword [fs_test_buffer+4], 'data'
    jne fs_test_fail
    ret

fs_test_bad_data:
    call fs_check
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_corrupt
    jne fs_test_fail
    xor eax, eax
    mov esi, fs_test_old_name
    require_success fs_lookup
    mov edi, fs_test_buffer
    mov byte [rdi], 0xAB
    call fs_read
    jnc fs_test_fail
    cmp byte [rdi], 0xAB
    jne fs_test_fail
    ret

; Вставляем сбой на последнем секторе транзакции. Неактивная таблица
; записана без нового заголовка, прежние метаданные должны уцелеть.
fs_test_write_fault:
    xor eax, eax
    mov esi, fs_test_old_name
    require_success fs_lookup
    mov byte [fs_test_inject_fault], 1
    mov esi, fs_test_payload
    mov ecx, FS_CAP
    call fs_write
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_io
    jne fs_test_fail
    cmp byte [fs_readonly], 1
    jne fs_test_fail
    mov byte [fs_test_inject_fault], 0
    require_success fs_init
    jmp fs_test_legacy

; Verify a single write/read above both the old editor cap and 64 KiB.
fs_test_large:
    mov edi, fs_test_buffer
    mov ecx, 131073
    mov al, 0xC5
    rep stosb
    xor eax, eax
    mov esi, fs_test_numbered_name
    mov edi, fs_test_buffer
    mov ecx, 131073
    require_success fs_save_new
    push rax
    require_success fs_init
    pop rax
    mov dword [fs_test_buffer], 0
    mov byte [fs_test_buffer+131072], 0
    mov byte [fs_test_buffer+131073], 0xFF
    mov byte [fs_test_buffer+131074], 0xAB
    dec ecx
    call fs_read_large
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_size
    jne fs_test_fail
    cmp dword [fs_test_buffer], 0
    jne fs_test_fail
    mov eax, 1
    inc ecx
    require_success fs_read_large
    cmp eax, 131073
    jne fs_test_fail
    cmp dword [fs_test_buffer], 0xC5C5C5C5
    jne fs_test_fail
    cmp byte [fs_test_buffer+131072], 0xC5
    jne fs_test_fail
    cmp word [fs_test_buffer+131073], 0xAB00
    jne fs_test_fail
    mov eax, 1
    mov esi, fs_test_buffer
    mov byte [fs_test_buffer], 0xAC
    require_success fs_write
    require_success fs_check
    ret

; Repeat creation + removal against the same primary IDE master and remount.
fs_test_stress:
    mov ebp, 1024
.next:
    xor eax, eax
    mov esi, fs_test_numbered_name
    mov edi, fs_test_payload
    mov ecx, 513
    require_success fs_save_new
    cmp eax, 1
    jne fs_test_fail
    require_success fs_remove
    dec ebp
    jnz .next
    require_success fs_init
    require_success fs_check
    cmp dword [fs_free_bytes], FS_CLUSTERS * 512
    jne fs_test_fail
    cmp dword [fs_free_slots], FS_MAX
    jne fs_test_fail
    cmp dword [fs_generation], 2049
    jne fs_test_fail
    ret

; Five 47-byte directory names and a 14-byte leaf make a 255-byte path.
; Reject one more byte, a malformed code point, and a move that would
; overflow a descendant's path. Then try resuming a stale reader.
fs_test_limits:
    xor eax, eax
    mov esi, fs_test_bad_name
    mov dl, 1
    call fs_create
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_name
    jne fs_test_fail
    xor eax, eax
    mov ebp, 5
    mov esi, fs_test_long_dir
    mov dl, 2
.nested:
    require_success fs_create
    dec ebp
    jnz .nested
    mov esi, fs_test_long_leaf
    mov edi, fs_test_payload
    mov ecx, 513
    require_success fs_save_new
    cmp eax, 6
    jne fs_test_fail
    mov edi, fs_test_buffer
    mov byte [rdi+256], 0xAB
    require_success fs_path
    cmp word [rdi+255], 0xAB00
    jne fs_test_fail
    xor eax, eax
    mov esi, edi
    require_success fs_lookup
    cmp eax, 6
    jne fs_test_fail
    mov eax, 5
    mov esi, fs_test_too_long
    mov dl, 1
    call fs_create
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_path
    jne fs_test_fail
    xor eax, eax
    mov dl, 2
    mov esi, fs_test_x
    require_success fs_create
    mov eax, 1
    xor edx, edx
    mov esi, fs_test_move
    call fs_move
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_path
    jne fs_test_fail
    mov eax, 6
    xor edx, edx
    require_success fs_read_chunk
    cmp eax, 512
    jne fs_test_fail
    mov eax, 6
    mov esi, fs_test_payload
    mov ecx, 513
    require_success fs_write
    mov eax, 6
    mov edx, 512
    call fs_read_chunk
    jnc fs_test_fail
    cmp dword [fs_error], fs_msg_stream
    jne fs_test_fail
    require_success fs_init
    require_success fs_check
    ret

fs_test_io:
    cmp byte [fs_test_inject_fault], 0
    je disk_io
    cmp ah, 3
    jne disk_io
    cmp edx, FS_META_B
    jne disk_io
    stc
    ret

fs_test_inject_fault db 0
fs_test_passed db 'STORAGE PASS',0
fs_test_failed db 'STORAGE FAIL',0
fs_test_numbered_name db 'entry '
fs_test_digits db '000',0
fs_test_russian db 'Длинное имя папки 1234567890',0
fs_test_leaf db 'Файл номер 256.txt',0
fs_test_old_name db '/work/note.txt',0
fs_test_src_dir db '/work',0
fs_test_copy_dir db '/copy',0
fs_test_bad_name db 0xED,0xA0,0x80,0
fs_test_long_dir times 47 db 'd'
                 db 0
fs_test_long_leaf db '12345678901234',0
fs_test_too_long db '123456789012345',0
fs_test_x db 'x',0
fs_test_move db '/x/'
             times 47 db 'd'
             db 0
fs_test_hello db 'Hello'
fs_test_payload times FS_CAP db 'A'
section .bss
fs_test_buffer resb 131075
section .text
