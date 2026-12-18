; Single-partition GPT profile. Validate protective MBR, both headers, both
; partition arrays, and absolute bounds before publishing the relative view.
section .bss
alignb 4
p3_gfirst resd 1
p3_glast resd 1
p3_gstart resd 1
p3_gcount resd 1
p3_gcrc resd 1
p3_guid resb 16
section .text
; EDX accumulator, ESI pointer, ECX bytes; reflected CRC32 (IEEE).
p3_crc:
    xor dl,[rsi]
    inc esi
    mov bl,8
.bit:
    shr edx,1
    jnc .next
    xor edx,0xedb88320
.next:
    dec bl
    jnz .bit
    loop p3_crc
    ret
p3_gpt:
    ; Traditional protective record for a fully covered 512-byte-sector disk.
    cmp dword [fx_sector+454],1
    jne fx_bad
    mov eax,[fx_drive_sectors]
    cmp eax,68
    jb fx_bad
    dec eax
    cmp [fx_sector+458],eax
    jne fx_bad
    cmp byte [fx_sector+466],0
    jne fx_bad
    cmp byte [fx_sector+482],0
    jne fx_bad
    cmp byte [fx_sector+498],0
    jne fx_bad
    mov r12d,1                     ; header LBA
    mov r13d,eax                   ; alternate LBA
    mov r14d,2                     ; partition table LBA
    xor r15d,r15d                  ; 0 primary, 1 backup
.header:
    mov eax,r12d
    call uide_read
    jc fx_bad
    mov rax,0x5452415020494645
    cmp [fx_sector],rax
    jne fx_bad
    cmp dword [fx_sector+8],0x10000
    jne fx_bad
    cmp dword [fx_sector+12],92
    jne fx_bad
    cmp dword [fx_sector+20],0
    jne fx_bad
    cmp [fx_sector+24],r12
    jne fx_bad
    cmp [fx_sector+32],r13
    jne fx_bad
    cmp [fx_sector+72],r14
    jne fx_bad
    cmp dword [fx_sector+80],128
    jne fx_bad
    cmp dword [fx_sector+84],128
    jne fx_bad
    mov eax,[fx_sector+16]
    mov dword [fx_sector+16],0
    mov esi,fx_sector
    mov ecx,92
    mov edx,-1
    call p3_crc
    not edx
    cmp eax,edx
    jne fx_bad
    mov rax,[fx_sector+40]
    cmp rax,34
    jb fx_bad
    mov rdx,[fx_sector+48]
    mov ecx,[fx_drive_sectors]
    sub ecx,34
    cmp rdx,rcx
    ja fx_bad
    cmp rdx,rax
    jb fx_bad
    test r15d,r15d
    jnz .backup
    mov [p3_gfirst],eax
    mov [p3_glast],edx
    mov eax,[fx_sector+88]
    mov [p3_gcrc],eax
    mov esi,fx_sector+56
    mov edi,p3_guid
    mov ecx,4
    rep movsd
    jmp .array
.backup:
    cmp eax,[p3_gfirst]
    jne fx_bad
    cmp edx,[p3_glast]
    jne fx_bad
    mov eax,[fx_sector+88]
    cmp eax,[p3_gcrc]
    jne fx_bad
    mov esi,fx_sector+56
    mov edi,p3_guid
    mov ecx,4
    repe cmpsd
    jne fx_bad
.array:
    xor r8d,r8d
    mov edx,-1
.sector:
    lea eax,[r14+r8]
    call uide_read
    jc fx_bad
    mov esi,fx_sector
    mov ecx,512
    call p3_crc
    test r8d,r8d
    jnz .remaining
    mov rsi,[fx_sector]
    or rsi,[fx_sector+8]
    jz fx_bad
    mov rsi,[fx_sector+16]
    or rsi,[fx_sector+24]
    jz fx_bad
    mov rax,[fx_sector+32]
    mov esi,[p3_gfirst]
    cmp rax,rsi
    jb fx_bad
    mov rcx,[fx_sector+40]
    mov esi,[p3_glast]
    cmp rcx,rsi
    ja fx_bad
    sub rcx,rax
    jc fx_bad
    inc ecx
    test r15d,r15d
    jnz .cmp_part
    mov [p3_gstart],eax
    mov [p3_gcount],ecx
    jmp .skip_first
.cmp_part:
    cmp eax,[p3_gstart]
    jne fx_bad
    cmp ecx,[p3_gcount]
    jne fx_bad
.skip_first:
    mov esi,fx_sector+128
    jmp .empty
.remaining:
    mov esi,fx_sector
.empty:
    mov rax,[rsi]
    or rax,[rsi+8]
    jnz fx_bad                    ; refuse multi-partition layout in this profile
    add esi,128
    cmp esi,fx_sector+512
    jb .empty
    inc r8d
    cmp r8d,32
    jb .sector
    not edx
    cmp edx,[p3_gcrc]
    jne fx_bad
    test r15d,r15d
    jnz .done
    xchg r12d,r13d
    lea r14d,[r12-32]
    inc r15d
    jmp .header
.done:
    mov eax,[p3_gstart]
    mov edx,[p3_gcount]
    clc
    ret
