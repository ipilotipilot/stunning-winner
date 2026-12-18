section .bss
alignb 8
p2_mutelf resb 4096
p2_ptids resq 3
p2_procmem resq 3
section .text
p2_root1 db 'p2-root-1=',0
p2_root2 db 'p2-root-2=',0
p2_roots_ok db 'CPL3 tests: roots and private mappings verified',0
p2_user_ok db 'CPL3 isolated completion, status, rejection and reclaim passed',0
p2_user_bad db 'CPL3 probe failed',0
p2_test_fail:
    mov esi,p2_user_bad
    jmp panic

p2_process_probe:
    mov rax,[pmm_free]
    mov [p2_procmem],rax
    mov rax,[heap_used]
    mov [p2_procmem+8],rax
    mov rax,[vmm_count]
    mov [p2_procmem+16],rax
    xor ebx,ebx
.spawn:
    mov edi,p2_native_demo
    mov esi,p2_native_end-p2_native_demo
    call kprocess_create
    test rax,rax
    jz p2_test_fail
    mov [p2_ptids+rbx*8],rax
    mov rdi,rax
    pushfq
    cli
    call kt_lookup
    mov rax,[rax+tcb.process]
    mov rax,[rax]
    mov esi,p2_root1
    test ebx,ebx
    jz .log
    mov esi,p2_root2
.log:
    call log_hex
    popfq
    inc ebx
    cmp ebx,2
    jb .spawn
    mov esi,p2_native_demo
    mov edi,p2_mutelf
    mov ecx,p2_native_end-p2_native_demo
    rep movsb
    mov edi,p2_mutelf
    mov esi,119               ; truncated header
    call kelf_check
    test eax,eax
    jnz p2_test_fail
    mov esi,p2_native_end-p2_native_demo
    or byte [rdi+68],2        ; reject RWX
    call kelf_check
    test eax,eax
    jnz p2_test_fail
    mov byte [rdi+68],5
    add qword [rdi+24],4096   ; entry outside RX image
    call kelf_check
    test eax,eax
    jnz p2_test_fail
    sub qword [rdi+24],4096
    mov word [rdi+120],0x0b0f ; own disposable fixture: UD2, exit status 128+6
    call kprocess_create
    test rax,rax
    jz p2_test_fail
    mov [p2_ptids+16],rax
    LOG p2_roots_ok
    mov edi,35                ; host can read both roots before reclaim
    call kthread_sleep
    xor ebx,ebx
.join:
    mov rdi,[p2_ptids+rbx*8]
    call kthread_join
    test eax,eax
    jz p2_test_fail
    mov eax,42
    cmp ebx,2
    jne .check
    mov eax,134
.check:
    cmp rax,rdx
    jne p2_test_fail
    mov rdi,[p2_ptids+rbx*8]
    call kthread_reap
    cmp eax,1
    jne p2_test_fail
    inc ebx
    cmp ebx,3
    jb .join
    mov rax,[heap_used]
    cmp rax,[p2_procmem+8]
    jne p2_test_fail
    mov rax,[vmm_count]
    cmp rax,[p2_procmem+16]
    jne p2_test_fail
    mov rax,[pmm_free]
    cmp rax,[p2_procmem]
    jne p2_test_fail
    LOG p2_user_ok
    xor eax,eax
    ret
