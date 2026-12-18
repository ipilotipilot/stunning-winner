; Preview 2's native ELF profile. The public shell runs only the bundled
; first-party demo. File identification/installation never transfers control.
; Per process: private PML4, PDP, PD, PT, code and stack physical pages.
; The lower PML4 entry is shared with the kernel and remains supervisor-only.
%define UBASE 0x8000000000                  ; PML4 index 1
%define USTACK (UBASE+8*4096)
%define UABI 0x4d590001
%define UROOT 0
%define UPTEXT 32
%define UPSTACK 40
%define UENTRY 48
; Kernel-owned process record, never mapped to Ring 3.
%define UIMAGE_BYTES 56
%define UPEER 64
%define UMAIL_N 72
%define UMAIL 80
%define UMAIL_MAX 64
; Private token: the guest cannot write the principal or mint any rights.
%define UTOKEN_UID (UMAIL+UMAIL_MAX)
%define UTOKEN_GID (UTOKEN_UID+4)
%define UTOKEN_CAPS (UTOKEN_GID+4)
%define UCAP_IPC 1
%define USIZE (UTOKEN_CAPS+8)
%define UIDS_SIZE 32
align 8
p2_native_demo:
    incbin "apps/native/threadcheck.elf"
p2_native_end:

; Input RDI=trusted kernel-memory span, RSI=length. Validate without executing.
; Version 1 accepts one page, one RX PT_LOAD, no interpreter, sections or relocations.
kelf_check:
    cmp rsi,120
    jb .bad
    cmp rsi,4096
    ja .bad
    cmp dword [rdi],0x464c457f
    jne .bad
    cmp dword [rdi+4],0xff010102
    jne .bad
    cmp qword [rdi+8],0
    jne .bad
    cmp dword [rdi+16],0x003e0002
    jne .bad
    cmp dword [rdi+20],1
    jne .bad
    cmp qword [rdi+32],64
    jne .bad
    cmp qword [rdi+40],0
    jne .bad
    cmp dword [rdi+48],UABI
    jne .bad
    cmp dword [rdi+52],0x00380040
    jne .bad
    cmp qword [rdi+56],1
    jne .bad
    cmp dword [rdi+64],1
    jne .bad
    cmp dword [rdi+68],5
    jne .bad
    cmp qword [rdi+72],0
    jne .bad
    mov rcx,UBASE
    cmp [rdi+80],rcx
    jne .bad
    cmp qword [rdi+88],0
    jne .bad
    cmp [rdi+96],rsi
    jne .bad
    cmp [rdi+104],rsi
    jne .bad
    cmp qword [rdi+112],4096
    jne .bad
    mov rax,[rdi+24]
    sub rax,rcx
    cmp rax,120
    jb .bad
    cmp rax,rsi
    jae .bad
    mov eax,1
    ret
.bad:
    xor eax,eax
    ret

; Trusted kernel buffer only. No shell path to arbitrary files.
kprocess_create:
    call kelf_check
    test eax,eax
    jz .ret
    ; Refuse user-mode creation on a CPU without NX.
    cmp qword [pte_nx],0
    je .bad
    pushfq
    cli
    push rbx
    push r12
    push r13
    push r14
    mov r12,rdi
    mov r13,rsi
    mov edi,USIZE
    call kmalloc
    test rax,rax
    jz .out
    mov rbx,rax
    mov rdi,rax
    mov ecx,USIZE/8
    xor eax,eax
    rep stosq
    mov dword [rbx+UTOKEN_UID],65534
    mov dword [rbx+UTOKEN_GID],65534
    ; A standalone guest starts with zero discretionary IPC capabilities.
    xor r14d,r14d
.pages:
    call pmm_table               ; bounded direct map for these six frames
    test rax,rax
    jz .cleanup
    mov [rbx+r14*8],rax
    mov rdi,rax
    xor eax,eax
    mov ecx,512
    rep stosq
    inc r14d
    cmp r14d,6
    jb .pages
    mov rdi,[rbx+UROOT]
    mov rax,[abs ROOT_PT]
    and al,~4                    ; user cannot traverse to any kernel mapping
    mov [rdi],rax
    mov rsi,[rbx+8]
    lea rax,[rsi+7]
    mov [rdi+8],rax              ; PML4[1]
    mov rdi,[rbx+16]
    lea rax,[rdi+7]
    mov [rsi],rax                ; PDP[0]
    mov rsi,[rbx+24]
    lea rax,[rsi+7]
    mov [rdi],rax                ; PD[0]
    mov rdi,[rbx+UPTEXT]
    lea rax,[rdi+5]              ; U/S=1, RW=0, NX=0
    mov [rsi],rax
    mov rax,[rbx+UPSTACK]
    or al,7
    bts rax,63
    mov [rsi+7*8],rax            ; RW, NX; pages 1..6 (including guard) absent
    mov rsi,r12
    mov rcx,r13
    rep movsb
    mov rax,[r12+24]
    mov [rbx+UENTRY],rax
    mov [rbx+UIMAGE_BYTES],r13
    mov edi,kprocess_enter
    xor esi,esi
    xor edx,edx
    call kthread_create
    test rax,rax
    jz .cleanup
    mov rdi,rax
    call kt_lookup
    mov [rax+tcb.process],rbx     ; publication is still inside original CLI
    mov rax,rdi
    jmp .out
.cleanup:
    mov rdi,rbx
    call kprocess_destroy
    xor eax,eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    popfq
.ret:
    ret
.bad:
    xor eax,eax
    ret

; Only after task is dead/off CPU, or on rollback before it ever ran.
kprocess_destroy:
    push rbx
    push r12
    mov rbx,rdi
    mov r12d,6
.next:
    dec r12d
    mov rdi,[rbx+r12*8]
    test rdi,rdi
    jz .skip
    ; All six frames came from pmm_table and have a writable supervisor
    ; direct alias. The process is not running. Scrub page tables, private
    ; stack and image before returning the frames to the allocator.
    push rdi
    xor eax,eax
    mov ecx,4096/8
    rep stosq
    pop rdi
    call pmm_release
    test eax,eax
    jz memory_failed
.skip:
    test r12d,r12d
    jnz .next
    mov rdi,rbx
    xor eax,eax
    mov ecx,USIZE/8
    rep stosq                    ; erase mailbox, credentials and endpoint IDs
    mov rdi,rbx
    call kfree
    pop r12
    pop rbx
    ret

kprocess_enter:
    cli
    mov rax,[sched_current]
    mov rax,[rax+tcb.process]
    push qword 0x23
    mov rdx,USTACK
    push rdx
    push qword 0x202
    push qword 0x2b
    push qword [rax+UENTRY]
    mov eax,0x23
    mov ds,ax
    mov es,ax
    xor eax,eax
    mov fs,ax
    mov gs,ax
    xor ebx,ebx
    xor ecx,ecx
    xor edx,edx
    xor esi,esi
    xor edi,edi
    xor ebp,ebp
    xor r8d,r8d
    xor r9d,r9d
    xor r10d,r10d
    xor r11d,r11d
    xor r12d,r12d
    xor r13d,r13d
    xor r14d,r14d
    xor r15d,r15d
    iretq

; int 80h ABI: RAX=number, RDI=first integer argument. All non-result GP
; registers preserved. Range-checked data transfers use owned physical frames.
kprocess_syscall:
    mov rax,[rbp+144]
    and eax,3
    cmp eax,3
    jne fault
    mov rcx,[sched_current]
    cmp qword [rcx+tcb.process],0
    je fault
    mov rax,[rbp+112]
    test rax,rax
    jz .version
    cmp rax,1
    je .id
    cmp rax,2
    je .exit
    cmp rax,3
    je .yield
    cmp rax,4
    je .ticks
    cmp rax,5
    je p3_sys_identity
    cmp rax,6
    je p3_sys_send
    cmp rax,7
    je p3_sys_recv
    cmp rax,8
    je p3_sys_peer
    cmp rax,9
    je p4_sys_restrict
    mov rax,-38
    jmp .store
.version:
    mov eax,65536
    jmp .store
.id:
    mov rax,[rcx+tcb.id]
    jmp .store
.ticks:
    mov rax,[ticks]
.store:
    mov [rbp+112],rax
    jmp irq_common.restore
.exit:
    mov rdi,[rbp+72]
    jmp kthread_exit
.yield:
    mov qword [rbp+112],0
    jmp irq_common.reschedule

; A synchronous exception in CPL3 kills only the offending process. Do not
; swallow machine check, NMI, or a fatal fault raised by the kernel itself.
kprocess_fault:
    cmp byte [sched_live],0
    je fault
    mov rdx,[rbp+144]
    and edx,3
    cmp edx,3
    jne fault
    cmp eax,2
    je fault
    cmp eax,8
    je fault
    cmp eax,18
    je fault
    mov rdx,[sched_current]
    cmp qword [rdx+tcb.process],0
    je fault
    lea rdi,[rax+128]
    jmp kthread_exit

%include "kernel/ipc_p3.asm"
