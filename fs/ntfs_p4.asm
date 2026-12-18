; NTFS 3.1 bounded read-only directory walk and nonresident data runs. Supported geometry: 512/4096/1024/4096.
; All sectors go through the checked, secondary-IDE-only uide_read routine.
section .bss
alignb 8
nt_blocks resd 1
nt_mft_lba resd 1
nt_records resd 1
nt_path resd 1
nt_len resd 1
nt_pass resd 1                        ; 0 validate, 1 list, 2 look up
nt_ref resq 1
nt_parent resd 1                      ; current directory record + sequence
nt_parent_seq resw 1
alignb 4
nt_index resd 1
nt_index_size resd 1
nt_data resd 1                        ; resident address or 0
nt_next_path resd 1
nt_depth resd 1
nt_ancestors resd 17                  ; root + up to 16 resolved directories
nt_nruns resd 1
nt_runs resd 2*64                     ; physical start LBA, end virtual sector (exclusive)
alignb 8
nt_rec resb 1024
nt_idx resb 4096
section .text
; Read ECX consecutive sectors from EAX into EDI. Preserve all GP.
nt_read:
    pusha
    mov ebx,eax
    mov ebp,ecx
.loop:
    mov eax,ebx
    call uide_read
    jc .bad
    mov esi,fx_sector
    mov ecx,128
    rep movsd
    inc ebx
    dec ebp
    jnz .loop
    popa
    clc
    ret
.bad:
    popa
    stc
    ret
; Restore multi-sector transfer protection only after validating each trailer.
; EDI=record, ECX=number of sectors, EDX=minimum USA offset, EBP=end of USA header space.
nt_fixup:
    movzx esi,word [rdi+4]
    test esi,1
    jnz fx_bad
    cmp esi,edx
    jb fx_bad
    lea eax,[rcx+1]
    cmp ax,[rdi+6]
    jne fx_bad
    lea eax,[rsi+rax*2]
    cmp eax,ebp
    ja fx_bad
    add esi,edi
    mov ax,[rsi]
    lea edi,[rdi+510]
.loop:
    cmp [rdi],ax
    jne fx_bad
    add esi,2
    mov dx,[rsi]
    mov [rdi],dx
    add edi,512
    loop .loop
    clc
    ret
; Record in range of initialized $MFT data, live, base record, offset-checked.
nt_record:
    cmp eax,[nt_records]
    jae fx_bad
    mov r11d,eax
    lea eax,[rax*2]
    add eax,[nt_mft_lba]
    jc fx_bad
    mov edi,nt_rec
    mov ecx,2
    call nt_read
    jc fx_bad
    cmp dword [nt_rec],'FILE'
    jne fx_bad
    cmp dword [nt_rec+44],r11d
    jne fx_bad
    cmp qword [nt_rec+32],0
    jne fx_bad
    test byte [nt_rec+22],1
    jz fx_bad
    cmp dword [nt_rec+28],1024
    jne fx_bad
    movzx ebp,word [nt_rec+20]
    test ebp,7
    jnz fx_bad
    mov eax,[nt_rec+24]
    cmp eax,1024
    ja fx_bad
    sub eax,8
    jc fx_bad
    cmp ebp,eax
    ja fx_bad
    mov edx,48
    jmp nt_fixup
; Find one attribute of requested type EAX with unnamed stream or "$I30"
; (EDX=0/1). Strictly bound all record walks, names and resident data headers.
; No attribute-list extensions supported. Return RBX=attribute, RSI=resident
; value, ECX=value size (if resident). Reject duplicate matches.
nt_attr:
    mov r8d,eax
    mov r9d,edx
    xor r10d,r10d
    movzx ebx,word [nt_rec+20]
    add ebx,nt_rec
    mov ebp,[nt_rec+24]
    add ebp,nt_rec
.next:
    lea edi,[rbx+4]
    cmp edi,ebp
    ja fx_bad
    cmp dword [rbx],-1
    je .end
    cmp dword [rbx],0x20
    je fx_bad
    lea edi,[rbx+24]
    cmp edi,ebp
    ja fx_bad
    mov ecx,[rbx+4]
    cmp ecx,24
    jb fx_bad
    test ecx,7
    jnz fx_bad
    mov eax,ebp
    sub eax,ebx
    cmp ecx,eax
    ja fx_bad
    cmp [rbx],r8d
    jne .skip
    movzx eax,byte [rbx+9]
    test r9d,r9d
    jz .unnamed
    cmp eax,4
    jne .skip
    movzx eax,word [rbx+10]
    cmp eax,24
    jb fx_bad
    lea edi,[rax+8]
    cmp edi,ecx
    ja fx_bad
    mov rdi,0x0030003300490024
    cmp [rbx+rax],rdi
    jne .skip
    jmp .matched
.unnamed:
    test eax,eax
    jnz .skip
.matched:
    test r10d,r10d
    jnz fx_bad
    mov r10d,ebx
.skip:
    add ebx,ecx
    jmp .next
.end:
    mov ebx,r10d
    test ebx,ebx
    jz fx_bad
    cmp word [rbx+12],0              ; compressed/encrypted/sparse not supported
    jne fx_bad
    cmp byte [rbx+8],1
    je .ok
    cmp byte [rbx+8],0
    jne fx_bad
    movzx esi,word [rbx+20]
    cmp esi,24
    jb fx_bad
    mov eax,[rbx+4]
    sub eax,esi
    jc fx_bad
    mov ecx,[rbx+16]
    cmp ecx,eax
    ja fx_bad
    add esi,ebx
.ok:
    clc
    ret
 ; System streams ($MFT and $I30 allocations) still need physical contiguity.
nt_run:
    call nt_map
    jc fx_bad
    cmp dword [nt_nruns],1
    jne fx_bad
    mov eax,[nt_runs]
    clc
    ret

; Fully decode mapping pairs BEFORE making any data accessible. Each offset
; is signed and relative to the START LCN of the previous run. A zero offset
; width is a sparse hole (unsupported). Exact allocation/init sizes required.
; Input RBX = checked nonresident attribute; returns ECX = logical byte size.
nt_map:
    cmp byte [rbx+8],1
    jne fx_bad
    cmp dword [rbx+4],64
    jb fx_bad
    cmp qword [rbx+16],0
    jne fx_bad
    cmp word [rbx+34],0
    jne fx_bad
    movzx esi,word [rbx+32]
    cmp esi,64
    jb fx_bad
    cmp esi,[rbx+4]
    jae fx_bad
    lea rsi,[rbx+rsi]
    mov edi,[rbx+4]
    add rdi,rbx                       ; byte past end of attribute
    xor r8d,r8d                       ; previous physical LCN
    xor r9d,r9d                       ; total virtual clusters
    xor r10d,r10d                     ; validated runs
.pair:
    cmp rsi,rdi
    jae fx_bad
    movzx edx,byte [rsi]
    inc rsi
    test edx,edx
    jz .end
    cmp r10d,64
    jae fx_bad
    mov ecx,edx
    and ecx,15
    shr edx,4
    cmp ecx,1
    jb fx_bad
    cmp ecx,4
    ja fx_bad
    cmp edx,1
    jb fx_bad
    cmp edx,4
    ja fx_bad
    lea rax,[rsi+rcx]
    add rax,rdx
    cmp rax,rdi
    jae fx_bad                        ; must still have room for terminator
    lea rsi,[rsi+rcx]
    xor r11d,r11d
.length:
    shl r11,8
    dec rsi
    mov r11b,[rsi]
    loop .length
    test r11,r11
    jz fx_bad
    mov rsi,rax                       ; just past signed delta bytes
    movsx r12,byte [rax-1]
    mov ecx,edx
    dec ecx
    jz .delta_done
.delta:
    dec rax
    shl r12,8
    mov r12b,[rax-1]
    loop .delta
.delta_done:
    add r8,r12
    jle fx_bad
    lea rax,[r8+r11]                  ; one past this physical run
    mov ecx,[nt_blocks]
    cmp rax,rcx
    ja fx_bad
    add r9,r11
    cmp r9,rcx
    ja fx_bad
    ; Reject duplicate/overlapping physical extents (including backward runs).
    xor edx,edx
    xor ebp,ebp                       ; previous virtual end, sectors
    lea r13,[r8*8]
    shl rax,3
.overlap:
    cmp edx,r10d
    je .save
    mov ecx,[abs nt_runs+rdx*8]
    mov r12d,[abs nt_runs+rdx*8+4]
    sub r12d,ebp
    add r12d,ecx
    cmp r13d,r12d
    jae .advance
    cmp eax,ecx
    ja fx_bad
.advance:
    mov ebp,[abs nt_runs+rdx*8+4]
    inc edx
    jmp .overlap
.save:
    mov [abs nt_runs+r10*8],r13d
    lea eax,[r9*8]
    mov [abs nt_runs+r10*8+4],eax
    inc r10d
    jmp .pair
.end:
    test r10d,r10d
    jz fx_bad
    lea rax,[r9-1]
    cmp rax,[rbx+24]
    jne fx_bad
    shl r9,12
    cmp r9,[rbx+40]
    jne fx_bad
    mov rcx,[rbx+48]
    cmp rcx,r9
    ja fx_bad
    cmp rcx,[rbx+56]
    jne fx_bad
    cmp rcx,0x40000000
    ja fx_bad
    mov [nt_nruns],r10d
    clc
    ret
nt_mount:
    cmp byte [fx_sector+13],8
    jne fx_bad
    cmp byte [fx_sector+64],-10
    jne fx_bad
    cmp byte [fx_sector+68],1
    jne fx_bad
    mov rax,[fx_sector+40]
    shr rax,3
    mov [nt_blocks],eax
    mov rdx,[fx_sector+48]
    test rdx,rdx
    jz fx_bad
    cmp rdx,rax
    jae fx_bad
    shl edx,3
    mov [nt_mft_lba],edx
    mov dword [nt_records],1
    xor eax,eax
    call nt_record
    jc fx_bad
    mov eax,0x80
    xor edx,edx
    call nt_attr
    jc fx_bad
    call nt_run
    jc fx_bad
    cmp eax,[nt_mft_lba]
    jne fx_bad
    shr ecx,10
    mov [nt_records],ecx
    mov eax,3
    call nt_record
    jc fx_bad
    mov eax,0x70
    xor edx,edx
    call nt_attr
    jc fx_bad
    cmp byte [rbx+8],0
    jne fx_bad
    cmp ecx,12
    jb fx_bad
    cmp dword [rsi+8],0x0103         ; v3.1 + clear volume flags, incl dirty
    jne fx_bad
    mov dword [nt_parent],5
    mov dword [nt_ancestors],5
    mov dword [nt_depth],0
    mov eax,5
    call nt_record
    jc fx_bad
nt_dir:
    test byte [nt_rec+22],2
    jz fx_bad
    mov ax,[nt_rec+16]
    mov [nt_parent_seq],ax
    mov eax,0x90
    mov edx,1
    call nt_attr
    jc fx_bad
    cmp byte [rbx+8],0
    jne fx_bad
    cmp ecx,48
    jb fx_bad
    cmp dword [rsi],0x30
    jne fx_bad
    cmp dword [rsi+4],1
    jne fx_bad
    cmp dword [rsi+8],4096
    jne fx_bad
    add esi,16
    sub ecx,16
    cmp byte [rsi+12],0
    jne .large
    mov edi,nt_idx
    mov [nt_index_size],ecx
    rep movsb
    mov dword [nt_index],nt_idx
    jmp .validate
.large:
    cmp byte [rsi+12],1
    jne fx_bad
    mov edi,[rsi]
    cmp edi,16
    jb fx_bad
    mov ebp,[rsi+4]
    cmp ebp,[rsi+8]
    ja fx_bad
    cmp [rsi+8],ecx
    ja fx_bad
    sub ebp,edi
    jc fx_bad
    cmp ebp,24
    jne fx_bad
    add esi,edi
    cmp dword [rsi+8],24             ; end-only root -> single child VCN 0
    jne fx_bad
    cmp word [rsi+12],3
    jne fx_bad
    cmp qword [rsi+16],0
    jne fx_bad
    mov eax,0xb0
    mov edx,1
    call nt_attr
    jc fx_bad
    cmp byte [rbx+8],0
    jne fx_bad
    cmp ecx,1
    jb fx_bad
    cmp byte [rsi],1
    jne fx_bad
    mov eax,0xa0
    mov edx,1
    call nt_attr
    jc fx_bad
    call nt_run
    jc fx_bad
    cmp ecx,4096
    jne fx_bad
    mov edi,nt_idx
    mov ecx,8
    call nt_read
    jc fx_bad
    cmp dword [nt_idx],'INDX'
    jne fx_bad
    cmp qword [nt_idx+16],0
    jne fx_bad
    mov edx,40
    mov ebp,[nt_idx+24]
    cmp ebp,4096-24
    ja fx_bad
    add ebp,24
    call nt_fixup
    jc fx_bad
    mov dword [nt_index],nt_idx+24
    mov dword [nt_index_size],4096-24
.validate:
    mov dword [nt_pass],0
    jmp nt_entries
; Leaf entries; names displayed/resolved only for printable ASCII root files;
; skip system metadata records and 8.3 aliases. Verify every bound before use.
nt_entries:
    mov ebp,[nt_index]
    cmp byte [rbp+12],0
    jne fx_bad
    mov ebx,[rbp]
    cmp ebx,16
    jb fx_bad
    test ebx,7
    jnz fx_bad
    mov r12d,[rbp+4]
    cmp r12d,[rbp+8]
    ja fx_bad
    mov eax,[nt_index_size]
    cmp [rbp+8],eax
    ja fx_bad
    add r12d,ebp
    add ebx,ebp
.loop:
    lea eax,[rbx+16]
    cmp eax,r12d
    ja fx_bad
    movzx r13d,word [rbx+8]
    test r13d,7
    jnz fx_bad
    cmp r13d,16
    jb fx_bad
    lea edi,[rbx+r13]
    cmp edi,r12d
    ja fx_bad
    cmp word [rbx+12],2
    je .end
    cmp word [rbx+12],0
    jne fx_bad
    movzx ecx,word [rbx+10]
    lea eax,[rcx+16]
    cmp eax,r13d
    ja fx_bad
    cmp ecx,66
    jb fx_bad
    movzx r14d,byte [rbx+16+64]
    lea eax,[r14*2+66]
    cmp eax,ecx
    jne fx_bad
    mov rax,[rbx+16]
    shl rax,16
    shr rax,16
    mov ecx,[nt_parent]
    cmp rax,rcx
    jne fx_bad
    mov ax,[nt_parent_seq]
    cmp [rbx+16+6],ax
    jne fx_bad
    cmp word [rbx+4],0
    jne .skip
    cmp dword [rbx],16
    jb .skip
    cmp byte [rbx+16+65],2
    je .skip
    cmp byte [rbx+16+65],3
    ja fx_bad
    cmp r14d,1
    jb fx_bad
    lea esi,[rbx+82]
    xor edx,edx
.chars:
    movzx eax,word [rsi+rdx*2]
    cmp eax,32
    jb .skip
    cmp eax,126
    ja .skip
    cmp al,'/'
    je .skip
    cmp al,92
    je .skip
    cmp al,':'
    je .skip
    inc edx
    cmp edx,r14d
    jb .chars
    cmp dword [nt_pass],1
    je .list
    cmp dword [nt_pass],2
    jne .skip
    cmp r14d,[nt_len]
    jne .skip
    mov edi,[nt_path]
    xor edx,edx
.match:
    mov al,[rsi+rdx*2]
    cmp al,[rdi+rdx]                 ; exact ASCII byte spelling
    jne .skip
    inc edx
    cmp edx,r14d
    jb .match
    cmp qword [nt_ref],0
    jne fx_bad
    mov rax,[rbx]
    mov [nt_ref],rax
    jmp .skip
.list:
    mov ecx,r14d
.emit:
    lodsw
    call term_emit
    loop .emit
    test dword [rbx+16+56],0x10000000
    jz .newline
    mov al,'/'
    call term_emit
.newline:
    call term_newline
.skip:
    add ebx,r13d
    jmp .loop
.end:
    cmp r13d,16
    jne fx_bad
    cmp word [rbx+10],0
    jne fx_bad
    cmp edi,r12d
    jne fx_bad
    clc
    ret
nt_list:
    cmp byte [rsi],0
    je .show
    call nt_walk
    jc nt_term_error
    call nt_descend
    jc nt_term_error
.show:
    mov dword [nt_pass],1
    call nt_entries
    jc nt_term_error
    ret

; Enter a checked directory and reject cycles even when an index is damaged.
nt_descend:
    mov eax,[nt_ref]
    mov ecx,[nt_depth]
    cmp ecx,16
    jae nt_err
    xor edx,edx
.seen:
    cmp eax,[abs nt_ancestors+rdx*4]
    je nt_err
    inc edx
    cmp edx,ecx
    jbe .seen
    mov [nt_depth],edx
    mov [abs nt_ancestors+rdx*4],eax
    mov [nt_parent],eax
    jmp nt_dir

; Resolve nonempty components; all directory keys and FILE_NAME records must
; agree on parent, sequence and spelling. No aliases, links or dot traversal.
nt_walk:
    xor ecx,ecx
.total:
    cmp byte [rsi+rcx],0
    je .component
    inc ecx
    cmp ecx,255
    jbe .total
    jmp nt_err
.component:
    mov [nt_path],esi
    xor ecx,ecx
.len:
    mov al,[rsi+rcx]
    test al,al
    jz .last
    cmp al,'/'
    je .next
    inc ecx
    jmp .len
.next:
    lea eax,[rsi+rcx+1]
    mov [nt_next_path],eax
    jmp .got
.last:
    mov dword [nt_next_path],0
.got:
    test ecx,ecx
    jz nt_err
    cmp byte [rsi],'.'
    jne .lookup
    cmp ecx,1
    je nt_err
    cmp ecx,2
    jne .lookup
    cmp byte [rsi+1],'.'
    je nt_err
.lookup:
    mov [nt_len],ecx
    mov qword [nt_ref],0
    mov dword [nt_pass],2
    call nt_entries
    jc nt_err
    cmp qword [nt_ref],0
    je nt_err
    mov eax,[nt_ref]
    call nt_record
    jc nt_err
    mov ax,[nt_ref+6]
    cmp ax,[nt_rec+16]
    jne nt_err
    ; The directory key must agree with the indexed live record's own
    ; FILE_NAME and 48-bit parent reference + sequence. Refuse hard links /
    ; multiple name attributes rather than selecting an ambiguous stream.
    mov eax,0x30
    xor edx,edx
    call nt_attr
    jc nt_err
    cmp byte [rbx+8],0
    jne nt_err
    cmp ecx,66
    jb nt_err
    mov eax,[nt_parent]
    cmp [rsi],eax
    jne nt_err
    cmp word [rsi+4],0
    jne nt_err
    mov ax,[nt_parent_seq]
    cmp ax,[rsi+6]
    jne nt_err
    movzx edx,byte [rsi+64]
    cmp edx,[nt_len]
    jne nt_err
    lea eax,[rdx*2+66]
    cmp eax,ecx
    ja nt_err
    mov edi,[nt_path]
    add esi,66
.name_check:
    xor eax,eax
    lodsw
    movzx ecx,byte [rdi]
    cmp eax,ecx
    jne nt_err
    inc edi
    dec edx
    jnz .name_check
    mov eax,0x10                     ; skip reparse points, sparse/encrypted/compressed
    xor edx,edx
    call nt_attr
    jc nt_err
    cmp byte [rbx+8],0
    jne nt_err
    cmp ecx,36
    jb nt_err
    test dword [rsi+32],0x4e00
    jnz nt_err
    cmp dword [nt_next_path],0
    je .found
    call nt_descend
    jc nt_err
    mov esi,[nt_next_path]
    jmp .component
.found:
    clc
    ret
nt_open:
    call nt_walk
    jc nt_err
    test byte [nt_rec+22],2
    jnz nt_err
    mov eax,0x80
    xor edx,edx
    call nt_attr
    jc nt_err
    mov dword [nt_data],0
    cmp byte [rbx+8],0
    jne .nr
    mov [nt_data],esi
    jmp .size
.nr:
    call nt_map
    jc nt_err
.size:
    cmp ecx,1048576
    ja nt_err
    mov [fx_size],ecx
    clc
    ret
; EAX=sector of stream; return pointer RSI. For resident only sector 0 is used.
nt_sector:
    mov esi,[nt_data]
    test esi,esi
    jz .nr
    shl eax,9
    add esi,eax
    clc
    ret
.nr:
    xor r10d,r10d
    xor r11d,r11d
.find:
    cmp r11d,[nt_nruns]
    jae nt_err
    cmp eax,[abs nt_runs+r11*8+4]
    jb .mapped
    mov r10d,[abs nt_runs+r11*8+4]
    inc r11d
    jmp .find
.mapped:
    sub eax,r10d
    add eax,[abs nt_runs+r11*8]
    jc nt_err
    call uide_read
    jc nt_err
    mov esi,fx_sector
    clc
    ret
nt_cat:
    xor r8d,r8d
    mov r9d,[fx_size]
.loop:
    test r9d,r9d
    jz .done
    mov eax,r8d
    call nt_sector
    jc nt_err
    mov ecx,512
    cmp ecx,r9d
    cmova ecx,r9d
    sub r9d,ecx
.byte:
    lodsb
    call term_emit
    loop .byte
    inc r8d
    jmp .loop
.done:
    clc
    ret
nt_term_error:
    mov esi,nt_msg
    jmp term_error
nt_err:
    mov esi,nt_msg
    stc
    ret
nt_msg db 'NTFS: unavailable name, damaged metadata or unsupported layout.',0
