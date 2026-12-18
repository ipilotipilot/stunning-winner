; MyFS3. 16-bit IDs and 32-bit file lengths on disk; addresses in low 4 GiB.
; No segment overrides. All workspace is part of the kernel's reserved BSS.
section .bss
alignb 16
fs_meta      resb 44*512
FS_SNAPSHOT  resb 44*512
FS_SECTOR    resb 512
FS_SCRATCH   resb FS_CAP
FS_MARKS     resb 2632+1
FS_ROOT      resb 64
section .text
FS_META_A       equ 160
FS_META_B       equ 204
FS_META_SECTORS equ 44
FS_META_BYTES   equ FS_META_SECTORS * 512
FS_DATA_LBA     equ 248
FS_CLUSTERS     equ 2880 - FS_DATA_LBA
FS_EOC          equ 0xFFFF
FS_ENTRIES      equ fs_meta + 512
FS_ENTRY_BYTES  equ 64
FS_END          equ FS_ENTRIES + FS_MAX * FS_ENTRY_BYTES
FS_FAT          equ FS_END - 2            ; Индекс кластера начинается с 1.
FE_KIND         equ 0
FE_PARENT       equ 2
FE_SIZE         equ 4
FE_HEAD         equ 8
FE_CRC          equ 10
FE_BIRTH        equ 12
FE_NAME         equ 16
%if FS_NAME != 47 || FS_MAX != 256 || FS_CLUSTERS != 2632 || FS_META_SECTORS != 44
    %error "MyFS3 buffer or directory layout mismatch"
%endif

%macro fs_enter 0
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
%endmacro

fs_return:
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    ret

fs_backup:
    pusha
    lea rsi, [fs_meta]
    lea rdi, [FS_SNAPSHOT]
    mov ecx, FS_META_BYTES / 8
    rep movsq
    popa
    ret

fs_restore:
    pusha
    lea rsi, [FS_SNAPSHOT]
    lea rdi, [fs_meta]
    mov ecx, FS_META_BYTES / 8
    rep movsq
    popa
    ret

; The ATA PIO driver consumes a flat pointer in EBX and sectors in EDX/ECX.
fs_io:
%ifdef FS_TEST
    call fs_test_io
%else
    call disk_io
%endif
    jnc .done
    mov dword [fs_error], fs_msg_io
.done:
    ret

; CRC-16/IBM. EAX — накопитель, ESI — данные, ECX — число байтов.
fs_crc:
    push rdx
    jrcxz .end
.byte:
    xor al, [rsi]
    inc esi
    mov dl, 8
.bit:
    shr ax, 1
    jnc .next
    xor ax, 0xA001
.next:
    dec dl
    jnz .bit
    loop .byte
.end:
    pop rdx
    ret

fs_meta_crc:
    push rbx
    movzx ebx, word [fs_meta+8]
    mov word [fs_meta+8], 0
    lea rsi, [fs_meta]
    mov ecx, FS_META_BYTES
    mov eax, 0xFFFF
    call fs_crc
    mov [fs_meta+8], bx
    pop rbx
    ret

; Строгий UTF-8. ESI указывает на имя, дополненное нулями до 48 байт.
; Не допускаем суррогаты, расширенные кодировки ASCII и значения > U+10FFFF.
fs_validate_name:
    pusha
    cmp byte [rsi], 0
    je .bad
    cmp word [rsi], '.'
    je .bad
    cmp dword [rsi], '..'
    je .bad
    lea edi, [rsi + FS_NAME + 1]
.next:
    cmp esi, edi
    jae .bad
    lodsb
    test al, al
    jz .padding
    cmp al, 32
    jb .bad
    cmp al, '/'
    je .bad
    cmp al, 92
    je .bad
    cmp al, 127
    jb .next
    cmp al, 0xC2
    jb .bad
    cmp al, 0xF4
    ja .bad
    mov ecx, 1
    cmp al, 0xE0
    jb .cont
    inc ecx
    cmp esi, edi
    jae .bad
    cmp al, 0xE0
    jne .surrogate
    cmp byte [rsi], 0xA0
    jb .bad
.surrogate:
    cmp al, 0xED
    jne .four
    cmp byte [rsi], 0xA0
    jae .bad
.four:
    cmp al, 0xF0
    jb .cont
    inc ecx
    cmp al, 0xF0
    jne .maximum
    cmp byte [rsi], 0x90
    jb .bad
.maximum:
    cmp al, 0xF4
    jne .cont
    cmp byte [rsi], 0x90
    jae .bad
.cont:
    cmp esi, edi
    jae .bad
    lodsb
    and al, 0xC0
    cmp al, 0x80
    jne .bad
    loop .cont
    jmp .next
.padding:
    cmp esi, edi
    je .ok
    lodsb
    test al, al
    jnz .bad
    jmp .padding
.ok:
    popa
    clc
    ret
.bad:
    popa
    stc
    ret

; EAX -> EBX. Корень не занимает слот в каталоге.
fs_entry:
    lea rbx, [FS_ROOT]
    test eax, eax
    jz .ok
    cmp eax, FS_MAX
    ja .missing
    imul ebx, eax, FS_ENTRY_BYTES
    add ebx, FS_ENTRIES - FS_ENTRY_BYTES
    cmp byte [rbx + FE_KIND], 0
    je .missing
.ok:
    clc
    ret
.missing:
    mov dword [fs_error], fs_msg_missing
    stc
    ret

; EAX=id -> BL=тип, EDX=родитель, ECX=размер, ESI=имя.
; [ESI+48] = поколение создания, [ESI+52] = CRC. Срок жизни до следующего stat.
fs_stat:
    call fs_entry
    jc .end
    push rdi
    lea rdi, [fs_stat_name]
    lea esi, [rbx + FE_NAME]
    mov ecx, FS_NAME + 1
    rep movsb
    mov ecx, [rbx + FE_BIRTH]
    mov [rdi], ecx
    movzx ecx, word [rbx + FE_CRC]
    mov [rdi+4], cx
    lea rsi, [fs_stat_name]
    pop rdi
    movzx edx, word [rbx + FE_PARENT]
    mov ecx, [rbx + FE_SIZE]
    movzx ebx, byte [rbx + FE_KIND]
    clc
.end:
    ret

; EAX=id, EDI=буфер FS_PATH. От конца буфера к началу, ограничение на весь путь.
fs_path:
    fs_enter
    push rax
    mov ebp, edi
    add edi, FS_PATH - 1
    mov byte [rdi], 0
    test eax, eax
    jz .slash
.next:
    call fs_entry
    jc .end
    lea esi, [rbx + FE_NAME]
    xor ecx, ecx
.length:
    cmp byte [rsi], 0
    je .copy
    inc esi
    inc ecx
    cmp ecx, FS_NAME
    ja .long
    jmp .length
.copy:
    jrcxz .long
    cmp edi, ebp
    jbe .long
    dec esi
    dec edi
    mov dl, [rsi]
    mov [rdi], dl
    loop .copy
    movzx eax, word [rbx + FE_PARENT]
    call fs_entry
    jc .end
    cmp byte [rbx + FE_KIND], 2
    jne .bad_parent
.slash:
    cmp edi, ebp
    jbe .long
    dec edi
    mov byte [rdi], '/'
    test eax, eax
    jnz .next
    mov esi, edi
    mov edi, ebp
    mov ecx, ebp
    add ecx, FS_PATH
    sub ecx, esi
    rep movsb
    clc
    jmp .end
.bad_parent:
    mov dword [fs_error], fs_msg_dir
    stc
    jmp .end
.long:
    mov dword [fs_error], fs_msg_path
    stc
.end:
    pop rax
    jmp fs_return

; EAX=каталог -> EAX=id компонента, CF=1 при отсутствии.
fs_find:
    mov edx, eax
    mov eax, 1
    lea rbx, [FS_ENTRIES]
.loop:
    cmp byte [rbx + FE_KIND], 0
    je .skip
    cmp [rbx + FE_PARENT], dx
    jne .skip
    lea rsi, [fs_component]
    lea edi, [rbx + FE_NAME]
    mov ecx, FS_NAME + 1
    repe cmpsb
    je .found
.skip:
    add ebx, FS_ENTRY_BYTES
    inc eax
    cmp eax, FS_MAX
    jbe .loop
    mov dword [fs_error], fs_msg_missing
    stc
    ret
.found:
    clc
    ret

; EAX=cwd, ESI=путь. При создании последний компонент должен быть свободен.
fs_lookup:
    fs_enter
    mov byte [fs_target], 0
    call fs_walk
    jmp fs_return

fs_destination:
    mov byte [fs_target], 1
fs_walk:
    cmp byte [rsi], 0
    je .invalid
    cmp byte [rsi], '/'
    jne .next
    xor eax, eax
.next:
    call fs_entry
    jc .end
    cmp byte [rbx + FE_KIND], 2
    jne .not_dir
.separators:
    cmp byte [rsi], '/'
    jne .token
    inc esi
    jmp .separators
.token:
    cmp byte [rsi], 0
    je .done
    lea rdi, [fs_component]
    mov ecx, FS_NAME + 1
    push rax
    xor al, al
    rep stosb
    pop rax
    lea rdi, [fs_component]
.char:
    mov dl, [rsi]
    test dl, dl
    jz .resolve
    cmp dl, '/'
    je .resolve
    cmp edi, fs_component + FS_NAME
    jae .invalid
    mov [rdi], dl
    inc edi
    inc esi
    jmp .char
.resolve:
    cmp word [fs_component], '.'
    je .more
    cmp dword [fs_component], '..'
    jne .ordinary
    movzx eax, word [rbx + FE_PARENT]
    jmp .more
.ordinary:
    push rsi
    lea rsi, [fs_component]
    call fs_validate_name
    pop rsi
    jc .invalid
    cmp byte [rsi], 0
    jne .lookup
    cmp byte [fs_target], 0
    je .lookup
    mov [fs_parent], eax
    call fs_find
    jnc .exists
    clc
    ret
.lookup:
    push rsi
    call fs_find
    pop rsi
    jc .end
.more:
    cmp byte [rsi], 0
    jne .next
.done:
    cmp byte [fs_target], 0
    jne .invalid
    clc
.end:
    ret
.exists:
    mov dword [fs_error], fs_msg_exists
    stc
    ret
.not_dir:
    mov dword [fs_error], fs_msg_dir
    stc
    ret
.invalid:
    mov dword [fs_error], fs_msg_name
    stc
    ret

; Для каждого активного ID длина абсолютного пути обязана оставаться < FS_PATH.
; Проверка всего дерева учитывает потомков при переносе каталога.
fs_check_tree:
    mov eax, 1
    lea rdi, [fs_scratch_path]
.next:
    call fs_entry
    jc .skip
    call fs_path
    jc .end
.skip:
    inc eax
    cmp eax, FS_MAX
    jbe .next
    clc
.end:
    ret

; До использования размеров и цепочек проверяем всю метаинформацию.
fs_validate:
    cmp dword [fs_meta], 'MFS3'
    jne .bad
    call fs_meta_crc
    cmp ax, [fs_meta+8]
    jne .bad
    xor eax, eax
    lea rdi, [FS_MARKS]
    mov ecx, FS_CLUSTERS + 1
    rep stosb
    lea rbx, [FS_ENTRIES]
.entry:
    cmp byte [rbx + FE_KIND], 0
    je .next
    cmp byte [rbx + FE_KIND], 2
    ja .bad
    jne .name
    cmp dword [rbx + FE_SIZE], 0
    jne .bad
.name:
    lea esi, [rbx + FE_NAME]
    lea rdi, [fs_component]
    mov ecx, FS_NAME + 1
    rep movsb
    lea rsi, [fs_component]
    call fs_validate_name
    jc .bad
    movzx eax, word [rbx + FE_PARENT]
    push rbx
    call fs_find
    pop rdx
    cmp edx, ebx
    jne .bad
    mov ecx, [rbx + FE_SIZE]
    cmp ecx, FS_CLUSTERS * 512
    ja .bad
    movzx edi, word [rbx + FE_HEAD]
    test ecx, ecx
    jnz .chain
    test edi, edi
    jnz .bad
    jmp .next
.chain:
    cmp edi, 1
    jb .bad
    cmp edi, FS_CLUSTERS
    ja .bad
    cmp byte [FS_MARKS+rdi], 0
    jne .bad
    mov byte [FS_MARKS+rdi], 1
    shl edi, 1
    movzx edi, word [FS_FAT+rdi]
    sub ecx, 512
    ja .chain
    cmp edi, FS_EOC
    jne .bad
.next:
    add ebx, FS_ENTRY_BYTES
    cmp ebx, FS_END
    jb .entry
    mov esi, 1
.orphans:
    cmp byte [FS_MARKS+rsi], 0
    jne .marked
    mov ebx, esi
    shl ebx, 1
    cmp word [FS_FAT+rbx], 0
    jne .bad
.marked:
    inc esi
    cmp esi, FS_CLUSTERS
    jbe .orphans
    jmp fs_check_tree
.bad:
    stc
    ret

fs_counts:
    pusha
    xor ecx, ecx
    lea rsi, [FS_ENTRIES]
.slot:
    cmp byte [rsi], 0
    jne .used
    inc ecx
.used:
    add esi, FS_ENTRY_BYTES
    cmp esi, FS_END
    jb .slot
    mov [fs_free_slots], ecx
    xor eax, eax
    mov esi, 2
.cluster:
    cmp word [FS_FAT+rsi], 0
    jne .allocated
    add eax, 512
.allocated:
    add esi, 2
    cmp esi, FS_CLUSTERS * 2
    jbe .cluster
    mov [fs_free_bytes], eax
    mov eax, [fs_meta+4]
    mov [fs_generation], eax
    popa
    ret

fs_load_table:
    mov ah, 2
    lea rbx, [fs_meta]
    mov ecx, FS_META_SECTORS
    call fs_io
    jc .done
    call fs_validate
    jnc .done
    mov dword [fs_error], fs_msg_corrupt
    stc
.done:
    ret

; Каждая таблица проверяется независимо. Повреждённые или старые носители
; не форматируем автоматически. Новый образ размечает инструмент сборки.
fs_init:
    fs_enter
    xor eax, eax
    lea rdi, [FS_ROOT]
    mov ecx, FS_ENTRY_BYTES / 8
    rep stosq
    mov byte [FS_ROOT], 2
    mov byte [FS_ROOT+FE_NAME], '/'
    mov byte [fs_readonly], 0
    mov dword [fs_active], 0
    mov dword [fs_free_bytes], 0
    mov dword [fs_free_slots], 0
    mov dword [fs_generation], 0
    mov dword [fs_stream_id], 0
    call ata_init
    jnc .mounted
    mov byte [fs_readonly], 1
    jmp .no_volume
.mounted:
    mov ebp, FS_META_A
.read:
    mov edx, ebp
    call fs_load_table
    jnc .inspect
    cmp dword [fs_error], fs_msg_io
    jne .next
    mov byte [fs_readonly], 1
    jmp .next
.inspect:
    mov eax, [fs_meta+4]
    cmp dword [fs_active], 0
    je .select
    sub eax, [fs_generation]
    test eax, eax
    jle .next
.select:
    mov eax, [fs_meta+4]
    mov [fs_generation], eax
    mov [fs_active], ebp
    call fs_backup
.next:
    cmp ebp, FS_META_B
    je .choose
    mov ebp, FS_META_B
    jmp .read
.choose:
    cmp dword [fs_active], 0
    je .no_volume
    call fs_restore
    call fs_counts
    cmp byte [fs_readonly], 0
    jne .io_error
    clc
    jmp fs_return
.no_volume:
    xor eax, eax
    lea rdi, [fs_meta]
    mov ecx, FS_META_BYTES / 8
    rep stosq
    cmp byte [fs_readonly], 0
    jne .io_error
    mov byte [fs_readonly], 1
    mov dword [fs_error], fs_msg_corrupt
    stc
    jmp fs_return
.io_error:
    mov dword [fs_error], fs_msg_io
    stc
    jmp fs_return

fs_begin:
    cmp byte [fs_readonly], 0
    je .start
    mov dword [fs_error], fs_msg_readonly
    stc
    ret
.start:
    ; A previous sequential reader must not walk a reused chain after a mutation.
    mov dword [fs_stream_id], 0
    mov dword [fs_hint], 1
    call fs_backup
    clc
    ret

; Заголовок с CRC пишется последним. До этого доступно предыдущее поколение.
fs_commit:
    push rax
    call fs_check_tree
    jc .rollback
    inc dword [fs_meta+4]
    call fs_meta_crc
    mov [fs_meta+8], ax
    mov edx, FS_META_A + FS_META_B
    sub edx, [fs_active]
    inc edx
    mov ah, 3
    lea rbx, [fs_meta+512]
    mov ecx, FS_META_SECTORS - 1
    call fs_io
    jc .io_error
    call ata_flush
    jc .io_error
    dec edx
    lea rbx, [fs_meta]
    mov ecx, 1
    call fs_io
    jc .io_error
    call ata_flush
    jc .io_error
    mov [fs_active], edx
    call fs_counts
    pop rax
    clc
    ret
.io_error:
    mov byte [fs_readonly], 1
    mov dword [fs_error], fs_msg_io
.rollback:
    pop rax
fs_rollback:
    call fs_restore
    stc
    ret

fs_file_entry:
    call fs_entry
    jc .end
    cmp byte [rbx + FE_KIND], 1
    je .end
    mov dword [fs_error], fs_msg_file
    stc
.end:
    ret

; Последовательное чтение с проверкой CRC. Поток закрывается на последнем
; секторе. Обычный fs_read передаёт вызывающему только проверенные данные.
fs_stream_open:
    mov [fs_stream_id], eax
    mov eax, [rbx + FE_SIZE]
    mov [fs_stream_left], eax
    movzx eax, word [rbx + FE_HEAD]
    mov [fs_stream_cluster], eax
    movzx eax, word [rbx + FE_CRC]
    mov [fs_stream_expect], eax
    mov dword [fs_stream_crc], 0xFFFF
    ret

; EDX = индекс кластера, AH = 2/3.
fs_sector_io:
    add edx, FS_DATA_LBA - 1
    lea rbx, [FS_SECTOR]
    mov ecx, 1
    jmp fs_io

; ECX — прочитано байт, FS_SECTOR — данные.
fs_pull:
    xor ecx, ecx
    cmp dword [fs_stream_left], 0
    je .end
    mov edx, [fs_stream_cluster]
    mov ah, 2
    call fs_sector_io
    jc .end
    mov ebx, [fs_stream_cluster]
    shl ebx, 1
    movzx eax, word [FS_FAT+rbx]
    mov [fs_stream_cluster], eax
    mov ecx, 512
    cmp [fs_stream_left], ecx
    jae .count
    mov ecx, [fs_stream_left]
.count:
    sub [fs_stream_left], ecx
    push rcx
    mov eax, [fs_stream_crc]
    lea rsi, [FS_SECTOR]
    call fs_crc
    mov [fs_stream_crc], eax
    pop rcx
    cmp dword [fs_stream_left], 0
    jne .end
    cmp eax, [fs_stream_expect]
    je .end
    mov dword [fs_error], fs_msg_corrupt
    stc
.end:
    ret

; EAX = ID, EDX = последовательное смещение, EDI = буфер на 513 байт.
; EAX = 0 в конце файла. Первое обращение всегда со смещением 0.
fs_read_chunk:
    fs_enter
    call fs_file_entry
    jc .done
    test edx, edx
    jnz .resume
    call fs_stream_open
    jmp .pull
.resume:
    cmp eax, [fs_stream_id]
    jne .invalid
    mov ecx, [rbx + FE_SIZE]
    sub ecx, [fs_stream_left]
    cmp ecx, edx
    jne .invalid
.pull:
    call fs_pull
    jnc .copy
    mov dword [fs_stream_id], 0
    jmp .done
.copy:
    mov eax, ecx
    lea rsi, [FS_SECTOR]
    rep movsb
    mov byte [rdi], 0
    clc
    jmp .done
.invalid:
    mov dword [fs_error], fs_msg_stream
    stc
.done:
    jmp fs_return

; Read directly into an uncommitted allocation. ECX is payload capacity.
; The caller supplies one additional byte for NUL and discards data on error.
fs_read_large:
    fs_enter
    call fs_file_entry
    jc fs_return
    cmp [rbx + FE_SIZE], ecx
    ja fs_too_big
    call fs_stream_open
    mov ebp, edi
.next:
    call fs_pull
    jc fs_return
    test ecx, ecx
    jz .done
    lea rsi, [FS_SECTOR]
    rep movsb
    jmp .next
.done:
    mov byte [rdi], 0
    mov eax, edi
    sub eax, ebp
    clc
    jmp fs_return

fs_read:
    fs_enter
    call fs_file_entry
    jc fs_return
    cmp dword [rbx + FE_SIZE], FS_CAP
    ja fs_too_big
    call fs_stream_open
    mov ebp, edi
    lea rdi, [FS_SCRATCH]
.next:
    call fs_pull
    jc fs_return
    jrcxz .copy
    lea rsi, [FS_SECTOR]
    rep movsb
    jmp .next
.copy:
    mov eax, edi
    sub eax, FS_SCRATCH
    mov ecx, eax
    lea rsi, [FS_SCRATCH]
    mov edi, ebp
    rep movsb
    mov byte [rdi], 0
    clc
    jmp fs_return

; Сверяем именно дисковую таблицу, а затем проверяем все непустые файлы.
fs_check:
    fs_enter
    mov edx, [fs_active]
    test edx, edx
    jz .bad
    call fs_backup
    call fs_load_table
    jc .restore
    lea rsi, [fs_meta]
    lea rdi, [FS_SNAPSHOT]
    mov ecx, FS_META_BYTES
    repe cmpsb
    je .restore
    mov dword [fs_error], fs_msg_corrupt
    stc
.restore:
    pushfq
    call fs_restore
    popfq
    jc fs_return
    mov ebp, 1
.next:
    mov eax, ebp
    call fs_entry
    jc .skip
    cmp byte [rbx + FE_KIND], 1
    jne .skip
    call fs_stream_open
.data:
    call fs_pull
    jc fs_return
    test ecx, ecx
    jnz .data
.skip:
    inc ebp
    cmp ebp, FS_MAX
    jbe .next
    clc
    jmp fs_return
.bad:
    mov dword [fs_error], fs_msg_corrupt
    stc
    jmp fs_return

; EDX = первый кластер освобождаемой цепочки.
fs_free_chain:
    cmp edx, FS_EOC
    je .done
    test edx, edx
    jz .done
    mov ebx, edx
    shl ebx, 1
    movzx edx, word [FS_FAT+rbx]
    mov word [FS_FAT+rbx], 0
    jmp fs_free_chain
.done:
    ret

; На диске старые данные остаются до фиксации таблицы. Ячейка fs_link
; указывает на поле начального кластера либо на предыдущее звено цепочки.
fs_insert_sector:
    pusha
    mov edx, [fs_hint]
.scan:
    cmp edx, FS_CLUSTERS
    ja .full
    mov ebx, edx
    shl ebx, 1
    cmp word [FS_FAT+rbx], 0
    je .free
    inc edx
    jmp .scan
.free:
    mov [fs_hint], edx
    inc dword [fs_hint]
    mov edi, [fs_link]
    mov [rdi], dx
    add ebx, FS_FAT
    mov word [rbx], FS_EOC
    mov [fs_link], ebx
    mov ah, 3
    call fs_sector_io
    popa
    ret
.full:
    mov dword [fs_error], fs_msg_full
    popa
    stc
    ret

; EAX=id, ESI=данные, ECX=длина. Дописывание заменяет только неполный хвост
; и выделяет следующие свободные кластеры, не копируя всё содержимое.
fs_append:
    fs_enter
    mov byte [fs_append_mode], 1
    jmp fs_write_existing
fs_write:
    fs_enter
    mov byte [fs_append_mode], 0
fs_write_existing:
    call fs_begin
    jc fs_return
    call fs_file_entry
    jc fs_return
    call fs_stage_memory
    jc fs_abort
    call fs_commit
    jmp fs_return

fs_too_big:
    mov dword [fs_error], fs_msg_size
    stc
    jmp fs_return
fs_abort:
    call fs_rollback
    jmp fs_return

; Вход как fs_write, EBX=запись. Старая цепочка не освобождается, пока
; новая не записана полностью. При ошибке достаточно откатить снимок FAT.
fs_stage_memory:
    cmp ecx, FS_CLUSTERS * 512
    ja .size
    pusha
    mov ebp, ebx
    mov [fs_total], ecx
    mov dword [fs_tail], 0
    mov dword [fs_write_crc], 0xFFFF
    lea edi, [rbx + FE_HEAD]
    movzx edx, word [rdi]
    cmp byte [fs_append_mode], 0
    je .replace
    test ecx, ecx
    jz .unchanged
    mov eax, [rbp + FE_SIZE]
    add [fs_total], eax
    cmp dword [fs_total], FS_CLUSTERS * 512
    ja .full
    test eax, eax
    jz .replace
    movzx ebx, word [rbp + FE_CRC]
    mov [fs_write_crc], ebx
    and eax, 511
    mov [fs_tail], eax
.locate:
    mov ebx, edx
    shl ebx, 1
    cmp word [FS_FAT+rbx], FS_EOC
    je .last
    lea edi, [rbx + FS_FAT]
    movzx edx, word [rdi]
    jmp .locate
.last:
    test eax, eax
    jz .aligned
    push rcx
    push rdx
    mov ah, 2
    call fs_sector_io
    pop rdx
    pop rcx
    jc .error
    jmp .replace
.aligned:
    lea edi, [rbx + FS_FAT]
    xor edx, edx
.replace:
    mov [fs_old_head], edx
    mov [fs_link], edi
    ; Не освобождать FAT[предыдущий] до выделения нового хвоста.
    ; Нулевая запись нужна только для усечения файла до нулевой длины.
    test ecx, ecx
    jnz .next
    mov word [rdi], 0
.next:
    test ecx, ecx
    jz .finish
    mov ebx, 512
    sub ebx, [fs_tail]
    cmp ecx, ebx
    jae .block
    mov ebx, ecx
.block:
    sub ecx, ebx
    push rcx
    lea rdi, [FS_SECTOR]
    add edi, [fs_tail]
    mov ecx, ebx
    rep movsb
    mov ecx, FS_SECTOR + 512
    sub ecx, edi
    xor eax, eax
    rep stosb
    push rsi
    lea rsi, [FS_SECTOR]
    add esi, [fs_tail]
    mov dword [fs_tail], 0
    mov ecx, ebx
    mov eax, [fs_write_crc]
    call fs_crc
    mov [fs_write_crc], eax
    pop rsi
    pop rcx
    call fs_insert_sector
    jc .error
    jmp .next
.finish:
    mov edx, [fs_old_head]
    call fs_free_chain
    mov eax, [fs_total]
    mov [rbp + FE_SIZE], eax
    mov eax, [fs_write_crc]
    mov [rbp + FE_CRC], ax
.unchanged:
    popa
    clc
    ret
.full:
    mov dword [fs_error], fs_msg_full
.error:
    popa
    stc
    ret
.size:
    mov dword [fs_error], fs_msg_size
    stc
    ret

; EAX=cwd, ESI=имя, DL=1 файл / 2 каталог -> EAX=id.
fs_create:
    fs_enter
    xor ecx, ecx
    cmp dl, 1
    je fs_new
    cmp dl, 2
    je fs_new
    mov dword [fs_error], fs_msg_name
    stc
    jmp fs_return

; EAX=cwd, ESI=имя, EDI=данные, ECX=размер -> EAX=id.
fs_save_new:
    fs_enter
    mov dl, 1
fs_new:
    call fs_begin
    jc fs_return
    mov [fs_new_kind], dl
    mov [fs_new_data], edi
    mov [fs_new_size], ecx
    call fs_destination
    jc fs_return
    call fs_allocate
    jc fs_return
    mov ecx, [fs_new_size]
    mov esi, [fs_new_data]
    mov byte [fs_append_mode], 0
    call fs_stage_memory
    jc fs_abort
    call fs_commit
    jmp fs_return

; Занять свободную запись для fs_new_kind, fs_parent и fs_component.
fs_allocate:
    lea rbx, [FS_ENTRIES]
    mov eax, 1
.slot:
    cmp byte [rbx + FE_KIND], 0
    je .found
    add ebx, FS_ENTRY_BYTES
    inc eax
    cmp eax, FS_MAX
    jbe .slot
    mov dword [fs_error], fs_msg_full
    stc
    ret
.found:
    push rax
    mov edi, ebx
    xor eax, eax
    mov ecx, FS_ENTRY_BYTES / 8
    rep stosq
    mov eax, [fs_generation]
    inc eax
    mov [rbx + FE_BIRTH], eax
    mov al, [fs_new_kind]
    mov [rbx + FE_KIND], al
    mov word [rbx + FE_CRC], 0xFFFF
    pop rax
    call fs_set_name
    clc
    ret

fs_set_name:
    mov edx, [fs_parent]
    mov [rbx + FE_PARENT], dx
    lea edi, [rbx + FE_NAME]
    lea rsi, [fs_component]
    mov ecx, FS_NAME + 1
    rep movsb
    ret

; EAX=id источника, EDX=cwd назначения, ESI=путь назначения -> EAX=новый id.
; Даже для большого дерева публикуется ровно одна таблица.
fs_copy:
    fs_enter
    call fs_tree_destination
    jc fs_return
    call fs_clone
    jc fs_abort
    call fs_commit
    jmp fs_return

; EAX = источник. Назначение определено в fs_component и fs_parent.
fs_clone:
    push rbp
    mov ebp, eax
    call fs_entry
    jc .done
    mov dl, [rbx + FE_KIND]
    mov [fs_new_kind], dl
    call fs_allocate
    jc .done
    push rax
    cmp byte [rbx + FE_KIND], 2
    je .directory
    lea edi, [rbx + FE_HEAD]
    mov [fs_link], edi
    mov edi, ebx
    mov eax, ebp
    call fs_entry
    mov ecx, [rbx + FE_SIZE]
    mov [rdi + FE_SIZE], ecx
    movzx ecx, word [rbx + FE_CRC]
    mov [rdi + FE_CRC], cx
    call fs_stream_open
.copy:
    call fs_pull
    jc .restore
    test ecx, ecx
    jz .restore
    call fs_insert_sector
    jc .restore
    jmp .copy
.directory:
    mov edi, eax
    mov eax, 1
.loop:
    call fs_entry
    jc .next
    cmp [rbx + FE_PARENT], bp
    jne .next
    push rax
    push rdi
    mov [fs_parent], edi
    lea esi, [rbx + FE_NAME]
    lea rdi, [fs_component]
    mov ecx, FS_NAME + 1
    rep movsb
    call fs_clone
    pop rdi
    pop rax
    jc .restore
.next:
    inc eax
    cmp eax, FS_MAX
    jbe .loop
    clc
.restore:
    pop rax
.done:
    pop rbp
    ret

; Проверка назначения до изменения записей. Запрещены корень и циклы.
fs_tree_destination:
    call fs_begin
    jc .end
    test eax, eax
    jz .busy
    push rax
    mov eax, edx
    call fs_destination
    pop rax
    jc .end
    call fs_entry
    jc .end
    mov edx, [fs_parent]
.ancestor:
    cmp edx, eax
    je .busy
    test edx, edx
    jz .end
    push rax
    mov eax, edx
    call fs_entry
    pop rax
    jc .end
    movzx edx, word [rbx + FE_PARENT]
    jmp .ancestor
.busy:
    mov dword [fs_error], fs_msg_busy
    stc
.end:
    ret

fs_move:
    fs_enter
    call fs_entry
    jc fs_return
    cmp byte [rbx+1],0x54             ; protect the mirrored original path
    je .trash
    cmp byte [rbx+1],0x74
    jne .ordinary
.trash:
    call tr_invalid
    jmp fs_return
.ordinary:
    call fs_tree_destination
    jc fs_return
    call fs_entry
    call fs_set_name
    call fs_commit
    jmp fs_return

fs_remove:
    fs_enter
    call fs_begin
    jc fs_return
    test eax, eax
    jz fs_busy
    cmp eax, [term_cwd]
    je fs_busy
    cmp eax, [files_cwd]
    je fs_busy
    call fs_entry
    jc fs_return
    lea rdi, [FS_ENTRIES]
.child:
    cmp byte [rdi + FE_KIND], 0
    je .next
    cmp [rdi + FE_PARENT], ax
    je fs_busy
.next:
    add edi, FS_ENTRY_BYTES
    cmp edi, FS_END
    jb .child
    mov byte [rbx + FE_KIND], 0
    movzx edx, word [rbx + FE_HEAD]
    call fs_free_chain
    call fs_commit
    jmp fs_return
fs_busy:
    mov dword [fs_error], fs_msg_busy
    stc
    jmp fs_return

fs_msg_io       db 'Disk I/O error', 0
fs_msg_corrupt  db 'Damaged filesystem', 0
fs_msg_readonly db 'Read-only volume', 0
fs_msg_missing  db 'Not found', 0
fs_msg_file     db 'Not a file', 0
fs_msg_dir      db 'Not a directory', 0
fs_msg_path     db 'Path too long', 0
fs_msg_name     db 'Invalid name', 0
fs_msg_exists   db 'Already exists', 0
fs_msg_size     db 'File too large', 0
fs_msg_full     db 'Volume full', 0
fs_msg_busy     db 'Busy or not empty', 0
fs_msg_stream   db 'Invalid stream offset', 0
fs_error        dd fs_msg_missing
fs_active       dd 0
fs_generation   dd 0
fs_free_bytes   dd 0
fs_free_slots   dd 0
fs_readonly     db 0
fs_component    times FS_NAME + 1 db 0
fs_parent       dd 0
fs_target       db 0
fs_new_kind     db 0
fs_new_data     dd 0
fs_new_size     dd 0
fs_scratch_path times FS_PATH db 0
fs_stat_name    times FS_NAME + 7 db 0
fs_stream_id      dd 0
fs_stream_left    dd 0
fs_stream_cluster dd 0
fs_stream_crc     dd 0
fs_stream_expect  dd 0
fs_hint           dd 0
fs_link           dd 0
fs_append_mode    db 0
fs_total          dd 0
fs_tail           dd 0
fs_write_crc      dd 0
fs_old_head       dd 0

%include "fs/trash_p5.asm"
