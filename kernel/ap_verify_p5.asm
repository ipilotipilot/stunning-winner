; Explicit opt-in QEMU/SeaBIOS experiment. Never included in release boots.
; Each AP consumes only its assigned immutable input and writes its private
; output; no calls into PMM, drivers, shared scheduler, BIOS or userspace.
%define P5_MMIO 0x60002000
%define P5_TRAMP 0x7000
%define P5_MAXCPU 16
%define P5_STACK 1024
p5_madt_ids:
    mov edx,[r14+4]
    lea rsi,[r14+44]
    lea rdi,[r14+rdx]
    xor ecx,ecx
    mov dword [p5_cpu_count],0
.next:
    cmp rsi,rdi
    jae .done
    movzx edx,byte [rsi+1]
    cmp byte [rsi],9
    je .return                    ; this experiment supports xAPIC only
    cmp byte [rsi],0
    jne .skip
    test byte [rsi+4],1
    jz .skip
    movzx eax,byte [rsi+3]
    cmp ecx,P5_MAXCPU
    jae .return
    cmp byte [p5_slot+rax],0     ; 1-based; reject duplicate
    jne .return
    mov [p5_ids+rcx],al
    inc ecx
    mov [p5_slot+rax],cl
.skip:
    add rsi,rdx
    jmp .next
.done:
    cmp ecx,[p3_acpi_cpus]
    jne .return
    mov [p5_cpu_count],ecx
.return:
    ret

; The normal kernel marked the low page NX. The SIPI stub only executes
; there with paging OFF, then jumps to high physical kernel code *before*
; enabling paging; it never strips NX or makes writable data executable.
align 8
p5_low:
bits 16
    cli
    cld
    lgdt [cs:p5_low_gdtr-p5_low]
    mov eax,cr0
    or al,1
    mov cr0,eax
    jmp dword 0x08:p5_ap_pm
p5_low_gdtr:
    dw 4*8-1
    dd p5_gdt
p5_low_end:
bits 32
p5_ap_pm:
    mov ax,0x10
    mov ds,ax
    mov es,ax
    mov ss,ax
    mov eax,1
    cpuid
    shr ebx,24
    movzx edi,byte [p5_slot+ebx]
    test edi,edi
    jz p5_halt32
    cmp edi,P5_MAXCPU
    ja p5_halt32
    imul esp,edi,P5_STACK
    add esp,p5_stacks
    lidt [p5_idtr32]
    mov eax,cr4
    or eax,1<<5
    mov cr4,eax
    mov eax,ROOT_PT
    mov cr3,eax
    mov ecx,0xc0000080
    rdmsr
    or eax,1<<8
    test dword [BI_EXT],1<<20
    jz .enable
    or eax,1<<11
.enable:
    wrmsr
    mov eax,cr0
    or eax,0x80010000
    mov cr0,eax
    jmp 0x18:p5_ap_long
p5_halt32:
    cli
    hlt
    jmp p5_halt32
bits 64
p5_ap_long:
    lidt [p5_idtr64]
    ; Work is gated until *all* APs have reached 64-bit entry. All vCPUs
    ; may then run simultaneously, but host thread parallelism isn't assumed.
    dec edi
    mov [p5_seen_id+rdi],bl
    mov [p5_stack_ptr+rdi*8],rsp
    mov byte [p5_state+rdi],1
.wait:
    pause
    cmp byte [p5_gate],0
    je .wait
    mov eax,[p5_n+rdi*4]
    xor edx,edx
.sum:
    add edx,eax
    dec eax
    jnz .sum
    mov [p5_result+rdi*4],edx
    mov byte [p5_state+rdi],2
p5_halt64:
    cli
    hlt
    jmp p5_halt64

align 8
p5_gdt:
    dq 0,0x00cf9a000000ffff,0x00cf92000000ffff,0x00af9a000000ffff
p5_idtr32: dw 32*8-1
    dd p5_idt32
p5_idtr64: dw 32*16-1
    dq p5_idt64
; Only called in explicit opt-in image; reject non-TCG or an unknown layout.
p5_ap_verify:
    pushfq
    pusha
    test dword [abs BI_CPUID],1<<9
    jz .unsupported
    mov eax,0x40000000
    cpuid
    cmp ebx,'TCGT'
    jne .unsupported
    cmp ecx,'CGTC'
    jne .unsupported
    cmp edx,'GTCG'
    jne .unsupported
    mov eax,[p5_cpu_count]
    test eax,eax
    jz .unsupported
    cmp eax,1
    je .one
    mov ecx,0x1b
    rdmsr
    test eax,1<<11
    jz .unsupported
    test eax,1<<10
    jnz .unsupported
    test eax,1<<8
    jz .unsupported
    test edx,edx
    jnz .unsupported
    and eax,-4096
    cmp eax,0xfee00000
    jne .unsupported
    mov esi,eax
    mov edi,P5_MMIO
    mov edx,0x1a              ; writable, UC (PWT + PCD), supervisor, NX
    call vmm_map
    test eax,eax
    jz .unsupported
    mov eax,[abs P5_MMIO+0x20]
    shr eax,24
    mov [p5_bsp],al
    cmp byte [p5_slot+rax],0
    je .map_skip
    mov eax,[abs P5_MMIO+0xf0]
    mov [p5_old_svr],eax
    or eax,0x100
    mov [abs P5_MMIO+0xf0],eax
    ; BIOS stage2 already checked all RAM from 4000h..60000h. Do not
    ; overwrite an enumerated mode table even in this controlled VM.
    mov eax,[abs BI_MODE_COUNT]
    cmp eax,(P5_TRAMP-MODES)/MODE_BYTES
    ja .svr_skip
    mov esi,p5_low
    mov edi,P5_TRAMP
    mov ecx,p5_low_end-p5_low
    rep movsb
    xor ebx,ebx
.idts:
    lea rdi,[p5_idt32+rbx*8]
    mov eax,p5_halt32
    mov [rdi],ax
    mov dword [rdi+2],0x8e000008
    shr eax,16
    mov [rdi+6],ax
    mov edi,ebx
    shl edi,4
    add edi,p5_idt64
    mov eax,p5_halt64
    mov [rdi],ax
    mov dword [rdi+2],0x8e000018
    shr eax,16
    mov [rdi+6],ax
    inc ebx
    cmp ebx,32
    jb .idts
    xor ebx,ebx
.jobs:
    movzx eax,byte [p5_ids+rbx]
    imul eax,eax,7
    add eax,13001
    mov [p5_n+rbx*4],eax
    inc ebx
    cmp ebx,[p5_cpu_count]
    jb .jobs
    mfence
    sti                       ; PIT is initialized; scheduler isn't active yet
    mov r12d,0xc500           ; asserted, level-triggered INIT
    call .ipi_all
    jc .failed
    call .delay
    mov r12d,0x8500           ; deassert INIT
    call .ipi_all
    jc .failed
    call .delay
    mov r12d,0x0600+(P5_TRAMP>>12)
    call .ipi_all
    jc .failed
    call .delay
    call .ipi_all
    jc .failed
    mov dl,1
    call .waitall
    jc .failed
    mov byte [p5_gate],1
    mov dl,2
    call .waitall
    jc .failed
    xor ebx,ebx
.results:
    movzx eax,byte [p5_ids+rbx]
    cmp al,[p5_bsp]
    je .advance
    cmp al,[p5_seen_id+rbx]
    jne .failed
    mov rcx,[p5_stack_ptr+rbx*8]
    lea edx,[rbx+1]
    imul edx,P5_STACK
    add edx,p5_stacks
    cmp rcx,rdx
    jne .failed
    mov ecx,[p5_n+rbx*4]
    lea edx,[rcx+1]
    imul ecx,edx
    shr ecx,1
    cmp ecx,[p5_result+rbx*4]
    jne .failed
    shl rax,32
    or rax,rcx
    mov esi,p5_msg_result
    call log_hex
.advance:
    inc ebx
    cmp ebx,[p5_cpu_count]
    jb .results
    LOG p5_msg_ok
    jmp .shutdown
.failed:
    LOG p5_msg_fail
.shutdown:
    ; Each AP parks itself at HLT on its private stack with IF clear and a
    ; private exception table. Do NOT report reset/wait-for-SIPI: a later
    ; INIT request alone is not evidence that the AP reached reset state.
    ; Release any AP still waiting at the gate after an experiment timeout.
    mov byte [p5_gate],1
    cli
    mov eax,[p5_old_svr]
    mov [abs P5_MMIO+0xf0],eax
    mov edi,P5_MMIO
    call vmm_unmap
    jmp .out
.svr_skip:
    mov eax,[p5_old_svr]
    mov [abs P5_MMIO+0xf0],eax
.map_skip:
    mov edi,P5_MMIO
    call vmm_unmap
.unsupported:
    LOG p5_msg_skip
    jmp .out
.one:
    LOG p5_msg_one
.out:
    popa
    popfq
    ret
.delay:
    mov rax,[ticks]
    add rax,2                 ; >=one full PIT interval; QEMU only
.wait_delay:
    hlt
    cmp [ticks],rax
    jb .wait_delay
    ret
.waitall:                     ; DL = expected per-slot state
    mov r8,[ticks]
    add r8,TIMER_HZ*3
.retry:
    xor ecx,ecx
.slot:
    mov al,[p5_ids+rcx]
    cmp al,[p5_bsp]
    je .another
    cmp [p5_state+rcx],dl
    jne .pending
.another:
    inc ecx
    cmp ecx,[p5_cpu_count]
    jb .slot
    clc
    ret
.pending:
    cmp [ticks],r8
    jae .expired
    hlt
    jmp .retry
.expired:
    stc
    ret
.ipi_all:                      ; target only the checked MADT IDs, never self
    xor ebx,ebx
.ipi_loop:
    movzx eax,byte [p5_ids+rbx]
    cmp al,[p5_bsp]
    je .skip
    shl eax,24
    mov [abs P5_MMIO+0x310],eax
    mov [abs P5_MMIO+0x300],r12d
    mov r8,[ticks]
    add r8,TIMER_HZ
.pending_ipi:
    test dword [abs P5_MMIO+0x300],1<<12
    jz .skip
    cmp [ticks],r8
    jae .expired
    pause
    jmp .pending_ipi
.skip:
    inc ebx
    cmp ebx,[p5_cpu_count]
    jb .ipi_loop
    clc
    ret
p5_msg_result db 'P5 AP id:sum=',0
p5_msg_ok db 'P5 AP checked all assigned jobs',0
p5_msg_fail db 'P5 AP probe failed/timeout; not SMP-ready',0
p5_msg_skip db 'P5 AP unsupported; no AP jobs',0
p5_msg_one db 'P5 AP single CPU; no AP jobs',0
section .bss
alignb 16
p5_stacks resb P5_MAXCPU*P5_STACK
p5_stack_ptr resq P5_MAXCPU
p5_state resb P5_MAXCPU
p5_ids resb P5_MAXCPU
p5_seen_id resb P5_MAXCPU
p5_slot resb 256
p5_n resd P5_MAXCPU
p5_result resd P5_MAXCPU
alignb 16
p5_idt32 resb 32*8
p5_idt64 resb 32*16
p5_gate resb 1
p5_bsp resb 1
alignb 4
p5_cpu_count resd 1
p5_old_svr resd 1
section .text
