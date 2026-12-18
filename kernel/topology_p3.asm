; Read-only BIOS ACPI inventory. No MMIO writes or AP startup. Stage 4+.
; A fixed supervisor-only read window is transient and used once, by BSP.
%define P3_ACPI_WINDOW 0x60001000
%define P3_ACPI_CAP 32768
p3_acpi_cpus dd 0
p3_acpi_ioapics dd 0
p3_acpi_valid db 0

; RDI physical, RSI destination in kernel, ECX bytes > 0. Only spans
; entirely inside one known ACPI range or reserved RAM adjoining usable RAM
; are accepted. MMIO apertures and arbitrary ranges are not probed.
p3_fwcopy:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12,rdi
    mov r13,rsi
    mov r14d,ecx
    cmp r12,0x100000
    jb .no
    test ecx,ecx
    jz .no
    mov r11,rdi
    add r11,rcx
    jc .no
    mov esi,E820
    mov ecx,[abs BI_MAP_COUNT]
.find:
    test ecx,ecx
    jz .no
    mov eax,[rsi+16]
    cmp eax,2
    jb .next
    cmp eax,4
    ja .next
    cmp rdi,[rsi]
    jb .next
    mov rdx,[rsi]
    add rdx,[rsi+8]
    jc .no
    cmp r11,rdx
    ja .next
    cmp eax,2
    jne .copy
    ; SeaBIOS puts firmware tables just past the last usable page. Do not
    ; treat unrelated reserved address space such as a PCI hole as RAM.
    mov r10,[rsi]
    mov esi,E820
    mov ecx,[abs BI_MAP_COUNT]
.adjacent:
    cmp dword [rsi+16],1
    jne .other
    mov rdx,[rsi]
    add rdx,[rsi+8]
    jc .no
    cmp rdx,r10
    je .copy
.other:
    add esi,24
    loop .adjacent
    jmp .no
.next:
    add esi,24
    dec ecx
    jmp .find
.copy:
    mov rsi,r12
    and rsi,-4096
    mov edi,P3_ACPI_WINDOW
    xor edx,edx
    call vmm_map
    test eax,eax
    jz .no
    mov ebx,r12d
    and ebx,4095
    mov r15d,4096
    sub r15d,ebx
    cmp r15,r14
    cmova r15,r14
    lea esi,[rbx+P3_ACPI_WINDOW]
    mov rdi,r13
    mov rcx,r15
    rep movsb
    mov edi,P3_ACPI_WINDOW
    call vmm_unmap
    add r12,r15
    add r13,r15
    sub r14,r15
    jnz .copy
    mov eax,1
    jmp .out
.no: xor eax,eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; Obtain a checked, heap-owned ACPI SDT copy. RDI=PA, ESI=signature.
p3_fwtable:
    push r12
    push r13
    push r14
    push r15
    sub rsp,40
    mov r12,rdi
    mov r13d,esi
    mov rsi,rsp
    mov ecx,36
    call p3_fwcopy
    test eax,eax
    jz .no
    cmp [rsp],r13d
    jne .no
    mov r14d,[rsp+4]
    cmp r14d,36
    jb .no
    cmp r14d,P3_ACPI_CAP
    ja .no
    mov edi,r14d
    call kmalloc
    test rax,rax
    jz .no
    mov r15,rax
    mov rdi,r12
    mov rsi,rax
    mov ecx,r14d
    call p3_fwcopy
    test eax,eax
    jz .release
    cmp [r15],r13d
    jne .release
    cmp [r15+4],r14d
    jne .release
    mov rsi,r15
    mov ecx,r14d
    xor eax,eax
.sum: add al,[rsi]
    inc rsi
    loop .sum
    test al,al
    jz .success
.release:
    mov rdi,r15
    call kfree
.no: xor eax,eax
    jmp .out
.success: mov rax,r15
.out:
    add rsp,40
    pop r15
    pop r14
    pop r13
    pop r12
    ret

; Legacy RSDP 20-byte checksum and RSDT. The 2.x extension is not consumed.
; EDI=start low physical, ESI=end exclusive; every RSDP read stays in span.
p3_fwrange:
    sub esi,20
    mov r10,0x2052545020445352
.loop:
    cmp edi,esi
    ja .none
    cmp [rdi],r10
    jne .next
    xor eax,eax
    mov ecx,20
.sum: add al,[rdi+rcx-1]
    loop .sum
    test al,al
    jnz .next
    mov eax,[rdi+16]
    test eax,eax
    jnz .ret
.next: add edi,16
    jmp .loop
.none: xor eax,eax
.ret: ret

p3_acpi_init:
    push rbx
    push r12
    push r13
    push r14
    push r15
    ; The zero page stays unmapped. Use a supervisor-only transient alias
    ; of physical page zero to read the EBDA segment, then remove the alias.
    mov edi,P3_ACPI_WINDOW
    xor esi,esi
    xor edx,edx
    call vmm_map
    test eax,eax
    jz .bios
    movzx ebx,word [abs P3_ACPI_WINDOW+0x40e]
    mov edi,P3_ACPI_WINDOW
    call vmm_unmap
    mov edi,ebx
    shl edi,4
    cmp edi,0x80000
    jb .bios
    cmp edi,0x9fc00
    ja .bios
    lea esi,[rdi+1024]
    call p3_fwrange
    test eax,eax
    jnz .root
.bios:
    mov edi,0xe0000
    mov esi,0x100000
    call p3_fwrange
    test eax,eax
    jz .out
.root:
    mov edi,eax
    mov esi,'RSDT'
    call p3_fwtable
    test rax,rax
    jz .out
    mov r12,rax
    mov r13d,[rax+4]
    sub r13d,36
    test r13d,3
    jnz .freeroot
    shr r13d,2
    xor ebx,ebx
.walk:
    cmp ebx,r13d
    jae .freeroot
    mov edi,[r12+36+rbx*4]
    inc ebx
    mov esi,'APIC'
    call p3_fwtable
    test rax,rax
    jz .walk
    mov r14,rax
    mov edx,[rax+4]
    cmp edx,44
    jb .freemadt
    lea rsi,[rax+44]
    lea rdi,[rax+rdx]
    xor r8d,r8d
    xor r9d,r9d
.record:
    mov rdx,rdi
    sub rdx,rsi
    jz .done
    cmp rdx,2
    jb .freemadt
    movzx ecx,byte [rsi+1]
    cmp ecx,2
    jb .freemadt
    cmp rcx,rdx
    ja .freemadt
    mov al,[rsi]
    test al,al
    jz .lapic
    cmp al,9
    je .x2
    cmp al,1
    jne .advance
    cmp ecx,12
    jb .freemadt
    inc r9d
    jmp .advance
.lapic:
    cmp ecx,8
    jb .freemadt
    test byte [rsi+4],1
    jmp .enabled
.x2:
    cmp ecx,16
    jb .freemadt
    test byte [rsi+8],1
.enabled:
    jz .advance
    inc r8d
.advance:
    add rsi,rcx
    jmp .record
.done:
    test r8d,r8d
    jz .freemadt
    mov [p3_acpi_cpus],r8d
    mov [p3_acpi_ioapics],r9d
    mov byte [p3_acpi_valid],1
%ifdef RT_SMP
    call rt_madt_ids
%endif
%ifdef AP_VERIFY_P5
    call p5_madt_ids       ; validated table at R14; decline x2APIC or ambiguous IDs
%endif
.freemadt:
    mov rdi,r14
    call kfree
.freeroot:
    mov rdi,r12
    call kfree
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
