; MyVolume 1, contiguous extents, 64-bit byte lengths and offsets.
%define VOL_SLOTS 1024
%define VOL_DATA 321
%define VOL_LOG 257
%define VR_KIND 0
%define VR_GEN 4
%define VR_BASE 8
%define VR_SIZE 16
%define VR_CRC 24
%define VR_VER 28
%define VR_NAME 32
%define VR_DEP 80
%define VR_CHECK 124

section .bss
alignb 16
vol_buf resb 512
vol_scratch resb 512
vol_outbuf resb 512
vol_crc_table resd 256
vol_pending resb 128
vol_parts resb 32
vol_name resb 48
vol_listing resb 64
vol_name2 resb 48
section .text
vol_gpt db 0
vol_mounted db 0
fat_mounted db 0
vol_readonly db 0
vol_dir dd 0
vol_gen dd 0
vol_start equ vol_parts
vol_sectors equ vol_parts+8
fat_start equ vol_parts+16
fat_sectors equ vol_parts+24
vol_guid db 3,0xad,0xf3,0x88,0x72,0x92,0x12,0x4c,0x90,0xcd,0x4d,0x79,0x4f,0x53,0x30,0x35
fat_guid db 0xa2,0xa0,0xd0,0xeb,0xe5,0xb9,0x33,0x44,0x87,0xc0,0x68,0xb6,0xb7,0x26,0x99,0xc7

; EAX prior CRC (initial zero), ESI bytes, ECX size -> EAX CRC-32.
vol_crc:
    push rdx
    not eax
    jrcxz .done
.loop:
    movzx edx,byte [rsi]
    inc esi
    xor dl,al
    shr eax,8
    xor eax,[vol_crc_table+rdx*4]
    dec ecx
    jnz .loop
.done:
    not eax
    pop rdx
    ret

vol_crc_init:
    xor ecx,ecx
.next:
    mov eax,ecx
    mov edx,8
.bit:
    shr eax,1
    jnc .step
    xor eax,0xedb88320
.step:
    dec edx
    jnz .bit
    mov [vol_crc_table+rcx*4],eax
    inc ecx
    cmp ecx,256
    jb .next
    ret

; RDX absolute sector -> vol_buf. Caller retains registers.
vol_read_raw:
    pusha
    mov ah,2
    mov edi,block_user
    mov ebx,vol_buf
    mov ecx,1
    call block_transfer
    popa
    ret

; AH operation, EBX buffer, RDX relative LBA, ECX sectors. Enforce partition boundary.
vol_io:
    pusha
    cmp ah,3
    jne .range
    cmp byte [vol_readonly],0
    jne .fail
.range:
    mov r8d,ecx
    add r8,rdx
    jc .fail
    cmp r8,[vol_sectors]
    ja .fail
    add rdx,[vol_start]
    mov edi,block_user
    call block_transfer
    popa
    ret
.fail:
    popa
    stc
    ret

; EAX native=0, FAT=1. RDX first, RCX count.
vol_partition:
    test rdx,rdx
    jz .invalid
    test rcx,rcx
    jz .invalid
    mov rdi,rdx
    add rdi,rcx
    jc .invalid
    cmp rdi,[block_user]
    ja .invalid
    shl eax,4
    cmp qword [vol_parts+rax],0
    jne .invalid
    mov [vol_parts+rax],rdx
    mov [vol_parts+rax+8],rcx
    clc
    ret
.invalid:
    stc
    ret

vol_scan:
    xor edx,edx
    call vol_read_raw
    jc .bad
    cmp word [vol_buf+510],0xaa55
    jne .bad
    mov r12d,vol_buf+446
    cmp byte [r12+4],0xee
    je .gpt
.mbr:
    test byte [r12],0x7f
    jnz .bad
    mov al,[r12+4]
    test al,al
    jz .advance
    cmp al,0x7f
    je .native
    cmp al,11
    je .fat
    cmp al,12
    jne .bad
.fat:
    mov eax,1
    jmp .range
.native:
    xor eax,eax
.range:
    mov edx,[r12+8]
    mov ecx,[r12+12]
    call vol_partition
    jc .bad
.advance:
    add r12d,16
    cmp r12d,vol_buf+510
    jb .mbr
    jmp .validate
.gpt:
    mov edx,1
    call vol_read_raw
    jc .bad
    mov rax,'EFI PART'
    cmp [vol_buf],rax
    jne .bad
    cmp dword [vol_buf+8],0x10000
    jne .bad
    cmp dword [vol_buf+12],92
    jne .bad
    mov ebx,[vol_buf+16]
    mov dword [vol_buf+16],0
    xor eax,eax
    mov esi,vol_buf
    mov ecx,92
    call vol_crc
    cmp eax,ebx
    jne .bad
    cmp qword [vol_buf+24],1
    jne .bad
    mov rax,[block_user]
    dec rax
    cmp [vol_buf+32],rax
    jne .bad
    cmp qword [vol_buf+72],2
    jne .bad
    cmp dword [vol_buf+80],128
    jne .bad
    cmp dword [vol_buf+84],128
    jne .bad
    mov rax,[block_user]
    dec rax
    mov r14d,[vol_buf+88]
    mov r15,[vol_buf+48]
    mov r13,[vol_buf+40]
    cmp r13,34
    jb .bad
    sub rax,33
    cmp r15,rax
    ja .bad
    mov r12d,2
    xor ebp,ebp
.read:
    mov edx,r12d
    call vol_read_raw
    jc .bad
    mov eax,ebp
    mov ecx,512
    mov esi,vol_buf
    call vol_crc
    mov ebp,eax
    mov ebx,vol_buf
.entry:
    mov rax,[rbx]
    or rax,[rbx+8]
    jz .next
    mov edi,vol_guid
    mov esi,ebx
    mov ecx,16
    repe cmpsb
    je .user
    mov edi,fat_guid
    mov esi,ebx
    mov ecx,16
    repe cmpsb
    jne .bad
    mov eax,1
    jmp .inspect
.user:
    xor eax,eax
.inspect:
    mov rdx,[rbx+32]
    mov rcx,[rbx+40]
    cmp rdx,r13
    jb .bad
    cmp rcx,r15
    ja .bad
    sub rcx,rdx
    jc .bad
    inc rcx
    call vol_partition
    jc .bad
.next:
    add ebx,128
    cmp ebx,vol_buf+512
    jb .entry
    inc r12d
    cmp r12d,34
    jb .read
    cmp ebp,r14d
    jne .bad
    mov byte [vol_gpt],1
.validate:
    mov rax,[vol_start]
    test rax,rax
    jz .ok
    mov rdx,[fat_start]
    test rdx,rdx
    jz .ok
    mov rcx,rax
    add rcx,[vol_sectors]
    cmp rcx,rdx
    jbe .ok
    add rdx,[fat_sectors]
    cmp rdx,rax
    ja .bad
.ok:
    clc
    ret
.bad:
    mov edi,vol_parts
    xor eax,eax
    mov ecx,4
    rep stosq
    stc
    ret

; Public mount routines preserve the nonvolatile kernel ABI.
mv_init:
    pusha
    call vol_crc_init
    call vol_identify
    jc .none
    call vol_scan
    jc .invalid
    xor eax,eax
    call mv_mount
    jc .fat
    LOG vol_ready
.fat:
    cmp qword [fat_start],0
    je .done
    mov eax,1
    call mv_mount
    jc .done
    LOG fat_ready
.done:
    popa
    ret
.none:
    LOG vol_absent
    jmp .done
.invalid:
    LOG vol_invalid
    jmp .done

mv_mount:
    mv_enter
    cmp eax,1
    je .fat
    test eax,eax
    jnz mv_invalid
    cmp byte [vol_mounted],1
    je mv_ok
    cmp qword [vol_start],0
    je mv_missing
    xor edx,edx
    mov ecx,1
    mov ebx,vol_buf
    mov ah,2
    call vol_io
    jc mv_io
    mov rax,'MYVFS5'
    cmp [vol_buf],rax
    jne mv_corrupt
    mov rax,[vol_sectors]
    cmp [vol_buf+8],rax
    jne mv_corrupt
    cmp dword [vol_buf+16],VOL_SLOTS
    jne mv_corrupt
    cmp dword [vol_buf+20],VOL_DATA
    jne mv_corrupt
    cmp dword [vol_buf+24],0
    jne mv_corrupt
    cmp dword [vol_buf+28],1
    jne mv_corrupt
    xor eax,eax
    mov esi,vol_buf
    mov ecx,32
    call vol_crc
    cmp eax,[vol_buf+32]
    jne mv_corrupt
    mov edi,VOL_SLOTS*128
    call kmalloc
    test eax,eax
    jz mv_nomem
    mov [vol_dir],eax
    mov ebx,eax
    mov ah,2
    mov ecx,VOL_SLOTS/4
    mov edx,1
    call vol_io
    jc .release
    call vol_validate
    jc .release
    mov byte [vol_mounted],1
    mov byte [vol_readonly],0
    jmp mv_ok
.release:
    mov edi,[vol_dir]
    call kfree
    mov dword [vol_dir],0
    jmp mv_corrupt
.fat:
    cmp byte [fat_mounted],1
    je mv_ok
    call mv_fat_probe
    jc mv_missing
    mov byte [fat_mounted],1
    jmp mv_ok

mv_umount:
    mv_enter
    cmp eax,1
    ja mv_invalid
    mov edi,mv_handles
.loop:
    mov ecx,[rdi]
    test ecx,ecx
    jz .next
    cmp ecx,5
    ja .next
    sete cl
    movzx ecx,cl
    cmp eax,ecx
    je mv_busy
.next:
    add edi,64
    cmp edi,mv_handles+64*64
    jb .loop
    test eax,eax
    jnz .fat
    mov edi,[vol_dir]
    test edi,edi
    jz mv_missing
    call kfree
    mov dword [vol_dir],0
    mov byte [vol_mounted],0
    jmp mv_ok
.fat:
    cmp byte [fat_mounted],0
    je mv_missing
    mov byte [fat_mounted],0
    jmp mv_ok

vol_validate:
    mov r12d,[vol_dir]
    lea r13d,[r12+VOL_SLOTS*128]
    mov dword [vol_gen],0
.slot:
    mov eax,[r12+VR_GEN]
    test eax,eax
    jnz .verify
    mov edi,r12d
    mov ecx,16
    repe scasq
    jne .bad
    jmp .next
.verify:
    cmp eax,[vol_gen]
    jbe .crc
    mov [vol_gen],eax
.crc:
    mov ecx,124
    mov esi,r12d
    xor eax,eax
    call vol_crc
    cmp eax,[r12+VR_CHECK]
    jne .bad
    mov eax,[r12]
    test eax,eax
    jz .next
    cmp eax,4
    ja .bad
    lea esi,[r12+VR_NAME]
    call fs_validate_name
    jc .bad
    cmp byte [r12+VR_DEP+43],0
    jne .bad
    mov r14,[r12+VR_BASE]
    mov r15,[r12+VR_SIZE]
    test r15,r15
    jz .empty
    cmp r14,VOL_DATA
    jb .bad
    add r15,511
    jc .bad
    shr r15,9
    add r15,r14
    jc .bad
    cmp r15,[vol_sectors]
    ja .bad
    jmp .other
.empty:
    test r14,r14
    jnz .bad
.other:
    mov ebx,[vol_dir]
.before:
    cmp ebx,r12d
    je .next
    mov eax,[rbx]
    test eax,eax
    jz .skip
    cmp eax,[r12]
    jne .extent
    lea esi,[rbx+VR_NAME]
    lea edi,[r12+VR_NAME]
    mov ecx,48
    repe cmpsb
    je .bad
.extent:
    mov rax,[rbx+VR_SIZE]
    add rax,511
    shr rax,9
    add rax,[rbx+VR_BASE]
    cmp rax,r14
    jbe .skip
    cmp r15,[rbx+VR_BASE]
    ja .bad
.skip:
    add ebx,128
    jmp .before
.next:
    add r12d,128
    cmp r12d,r13d
    jb .slot
    clc
    ret
.bad:
    stc
    ret

; R12 points at an existing slot. vol_pending is a complete replacement record.
; Flush any data first, then write one 512-byte directory sector and flush.
vol_commit:
    pusha
    xor r13d,r13d
    cmp byte [vol_readonly],0
    jne .failed
    mov eax,[vol_gen]
    inc eax
    jz .failed
    mov [vol_pending+VR_GEN],eax
    mov esi,vol_pending
    mov ecx,124
    xor eax,eax
    call vol_crc
    mov [vol_pending+VR_CHECK],eax
    mov edx,r12d
    sub edx,[vol_dir]
    mov ebp,edx
    and ebp,511
    and edx,-512
    mov esi,[vol_dir]
    add esi,edx
    mov edi,vol_outbuf
    mov ecx,64
    rep movsq
    lea edi,[rbp+vol_outbuf]
    mov esi,vol_pending
    mov ecx,16
    rep movsq
    shr edx,9
    inc edx
    inc r13d
    call vol_flush
    jc .failed
    mov ah,3
    mov ebx,vol_outbuf
    mov ecx,1
    inc r13d
    call vol_io
    jc .failed
    inc r13d
    call vol_flush
    jc .failed
    mov edi,r12d
    mov esi,vol_pending
    mov ecx,16
    rep movsq
    inc dword [vol_gen]
    popa
    clc
    ret
.failed:
    mov rax,r13
    shl rax,16
    mov ah,[ata_status]
    mov al,[ata_error]
    mov esi,.why
    call log_hex
    mov byte [vol_readonly],1
    popa
    stc
    ret
.why db 'MyVolume commit failure (phase/status/error)=',0

; RDX proposed start, RCX length in sectors. First free contiguous extent.
vol_extent:
    push rbx
    push rsi
    push rdi
    mov esi,[vol_dir]
    lea edi,[rsi+VOL_SLOTS*128]
    cmp rdx,VOL_DATA
    jae .scan
    mov edx,VOL_DATA
.scan:
    mov rax,rdx
    add rax,rcx
    jc .full
    cmp rax,[vol_sectors]
    ja .full
    mov ebx,esi
.test:
    cmp ebx,edi
    jae .ok
    cmp dword [rbx],0
    je .next
    cmp [rbx+VR_BASE],rax
    jae .next
    mov r8,[rbx+VR_SIZE]
    add r8,511
    shr r8,9
    add r8,[rbx+VR_BASE]
    cmp r8,rdx
    jbe .next
    mov rdx,r8
    jmp .scan
.next:
    add ebx,128
    jmp .test
.ok:
    clc
    jmp .end
.full:
    stc
.end:
    pop rdi
    pop rsi
    pop rbx
    ret
