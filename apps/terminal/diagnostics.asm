; Native diagnostics. Values come from kernel state, CPUID, PCI config ports
; and MyFS3. All output uses the ordinary Terminal pipeline.
term_cmd_arch:
    mov esi, term_arch
    jmp term_puts

term_cmd_lscpu:
    call term_cmd_cpus
    mov esi, term_mode_title
    call term_puts
    mov esi, sys_features
    call term_puts
    xor eax, eax
    cpuid
    mov [term_brand], ebx
    mov [term_brand+4], edx
    mov [term_brand+8], ecx
    mov byte [term_brand+12], 0
    mov esi, term_vendor_title
    call term_append
    mov esi, term_brand
    call term_puts
    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000004
    jb .done
    mov esi, term_model_title
    call term_append
    mov esi, cpu_vendor           ; the kernel cached CPUID 80000002h..04h
    call term_skip_spaces
    call term_puts
.done:
    mov esi, term_cpu_sig
    call term_append
    mov eax, 1
    cpuid
    mov ecx, 8
    call term_hex
    call term_newline
    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000008
    jb .end
    mov esi, term_widths
    call term_append
    mov eax, 0x80000008
    cpuid
    movzx ecx, al
    call term_num
    mov esi, term_space
    call term_append
    movzx ecx, ah
    call term_num
    call term_newline
.end:
    cmp byte [p3_acpi_valid],0
    je .missing
    mov esi,.madt
    call term_append
    mov ecx,[p3_acpi_cpus]
    call term_num
    mov esi,.io
    call term_append
    mov ecx,[p3_acpi_ioapics]
    call term_num
    jmp term_newline
.missing: mov esi,.unknown
    jmp term_puts
.madt db 'ACPI MADT enabled CPU entries: ',0
.io db ' / executing: 1 / I/O APICs: ',0
.unknown db 'ACPI MADT unavailable; executing: 1 (BSP).',0

term_cmd_free:
    cmp dword [term_argc], 0
    je .kib
    mov edi, term_k_flag
    call term_bytes_equal
    je .kib
    mov edi, term_b_flag
    call term_bytes_equal
    jne term_usage
    xor ecx, ecx
    jmp term_memory
.kib:
    mov ecx, 10
; ECX = unit shift from bytes. Counters are 64-bit counts of 4 KiB pages.
term_memory:
    mov esi, term_mem_bytes
    test ecx, ecx
    jz .show
    mov esi, term_mem_kib
.show:
    call term_puts
    mov rbx, [pmm_total]
    mov rdx, [pmm_free]
    shl rbx, 12
    shl rdx, 12
    shr rbx, cl
    shr rdx, cl
    mov rcx, rbx
    call term_num
    mov esi, term_space
    call term_append
    sub rcx, rdx
    call term_num
    call term_append
    mov rcx, rdx
    call term_num
    jmp term_newline

term_cmd_vmstat:
    mov esi, term_pmm_msg
    mov rcx, [pmm_total]
    mov rdx, [pmm_free]
    call .pair
    mov esi, term_heap_msg
    mov rcx, [heap_size]
    mov rdx, [heap_used]
    call .pair
    mov esi, term_mapping_msg
    mov rcx, [pt_pages]
    mov rdx, [vmm_count]
    call .pair
    mov esi, term_tick_msg
    call term_append
    call read_ticks
    mov rcx, rax
    call term_num
    jmp term_newline
.pair:
    call term_append
    call term_num
    mov esi, term_space
    call term_append
    mov rcx, rdx
    call term_num
    jmp term_newline

term_cmd_dmesg:
    mov esi, boot_log
    call term_strlen
    jmp term_print_bytes

; PCI configuration mechanism #1, segment 0. Probe function 0 on all
; buses/devices, then remaining functions when the slot is populated.
; Only the address port is written. Leave it as we found it.
term_cmd_lspci:
    mov dx, 0xCF8
    in eax, dx
    push rax
    xor ebx, ebx                ; bus:device.function, packed 8:5:3
    xor ebp, ebp
.probe:
    mov eax, ebx
    shl eax, 8
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    cmp ax, 0xFFFF
    je .missing
    inc ebp
    mov edi, eax
    mov eax, ebx
    shr eax, 8
    mov ecx, 2
    call term_hex
    mov al, ':'
    call term_emit
    movzx eax, bl
    shr eax, 3
    call term_hex
    mov al, '.'
    call term_emit
    mov eax, ebx
    and eax, 7
    mov ecx, 1
    call term_hex
    mov al, ' '
    call term_emit
    mov eax, ebx
    shl eax, 8
    or eax, 0x80000008
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    shr eax, 16
    mov ecx, 4
    call term_hex
    mov al, ' '
    call term_emit
    mov eax, edi
    call term_hex
    mov al, ':'
    call term_emit
    mov eax, edi
    shr eax, 16
    call term_hex
    call term_newline
    jmp .advance
.missing:
    test bl, 7
    jnz .advance
    add ebx, 7
.advance:
    inc ebx
    cmp ebx, 65536
    jb .probe
    pop rax
    mov dx, 0xCF8
    out dx, eax
    test ebp, ebp
    jnz .done
    mov esi, term_no_pci
    jmp term_puts
.done:
    ret

; One row contains eight bytes, fitting the smallest terminal. A MyFS3
; sector holds an integral number of rows. A pipe may provide any length.
term_cmd_xxd:
    mov byte [term_dump_mode], 2
    mov edi, term_plain_flag
    jmp term_dump
term_cmd_hexdump:
    mov byte [term_dump_mode], 0
    mov edi, term_canonical_flag
term_dump:
    mov dword [term_dump_offset], 0
    mov ebx, [term_argc]
    cmp byte [rsi], '-'
    jne .source
    call term_bytes_equal
    jne term_usage
    inc byte [term_dump_mode]
    mov esi, [term_arg2]
    dec ebx
.source:
    cmp byte [term_piped], 0
    je .file
    test ebx, ebx
    jnz term_usage
    mov ecx, [term_data_len]
    jmp term_dump_block
.file:
    cmp ebx, 1
    jne term_usage
    call term_lookup
    jc term_fs_error
    mov [term_file_id], eax
.read:
    mov eax, [term_file_id]
    mov edx, [term_dump_offset]
    mov edi, term_scratch
    call fs_read_chunk
    jc term_fs_error
    test eax, eax
    jz .done
    push rax
    mov ecx, eax
    call term_dump_block
    pop rax
    cmp dword [term_out_len], FS_CAP
    ja .done
    cmp eax, 512
    je .read
.done:
    ret

term_dump_block:
    mov esi, term_scratch
    lea ebp, [rsi+rcx]
.row:
    cmp esi, ebp
    jae .done
    cmp dword [term_out_len], FS_CAP
    ja .done
    cmp byte [term_dump_mode], 3
    je .data
    mov eax, [term_dump_offset]
    mov ecx, 8
    call term_hex
    mov al, ' '
    cmp byte [term_dump_mode], 2
    jne .offset
    mov al, ':'
.offset:
    call term_emit
    mov al, ' '
    call term_emit
.data:
    xor ebx, ebx
    mov edi, esi
.byte:
    cmp esi, ebp
    jae .pad
    lodsb
    mov ecx, 2
    call term_hex
    inc dword [term_dump_offset]
    jmp .group
.pad:
    cmp byte [term_dump_mode], 3
    je .lf
    mov al, ' '
    call term_emit
    call term_emit
.group:
    inc ebx
    cmp byte [term_dump_mode], 3
    je .more
    cmp byte [term_dump_mode], 2
    jne .space
    test bl, 1
    jnz .more
.space:
    mov al, ' '
    call term_emit
.more:
    cmp ebx, 8
    jb .byte
    cmp byte [term_dump_mode], 1
    jb .lf
    cmp byte [term_dump_mode], 2
    ja .lf
    mov al, ' '
    call term_emit
    mov al, '|'
    call term_emit
.ascii:
    mov al, [rdi]
    cmp al, 32
    jb .dot
    cmp al, 126
    jbe .show
.dot:
    mov al, '.'
.show:
    call term_emit
    inc edi
    cmp edi, esi
    jb .ascii
    mov al, '|'
    call term_emit
.lf:
    call term_newline
    jmp .row
.done:
    ret

; EAX value, ECX count of hexadecimal digits. Preserve all registers.
term_hex:
    push rax
    push rcx
    push rdx
    mov edx, eax
    shl ecx, 2
.next:
    sub ecx, 4
    mov eax, edx
    shr eax, cl
    and eax, 15
    mov al, [abs term_hex_digits+rax]
    call term_emit
    test ecx, ecx
    jnz .next
    pop rdx
    pop rcx
    pop rax
    ret

term_hex_digits     db '0123456789abcdef'
term_vendor_title   db 'Vendor  ', 0
term_model_title    db 'Model   ', 0
term_mode_title     db 'Architecture  x86-64 Long Mode', 0
term_cpu_sig        db 'CPUID signature  ', 0
term_widths         db 'Address bits (physical / linear)  ', 0
term_brand          times 13 db 0
term_mem_bytes      db 'Managed / used / free (bytes)', 0
term_mem_kib        db 'Managed / used / free (KiB)', 0
term_pmm_msg        db 'Pages (managed / free)  ', 0
term_heap_msg       db 'Heap bytes (capacity / used)  ', 0
term_mapping_msg    db 'Page tables / dynamic mappings  ', 0
term_tick_msg       db 'PIT ticks  ', 0
term_no_pci         db 'No PCI functions detected.',0
term_plain_flag     db '-p',0
term_canonical_flag db '-C',0
term_b_flag         db '-b',0
term_k_flag         db '-k',0
term_dump_mode      db 0
term_dump_offset    dd 0
