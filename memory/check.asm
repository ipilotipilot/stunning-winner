; PMM / VMM / heap boot smoke tests. Fault injection compiled only for tests.
memory_test:
    call pmm_alloc
    test rax,rax
    jz memory_failed
    mov r12,rax
    mov rdi,rax
    call pmm_release
    test eax,eax
    jz memory_failed
    mov rdi,r12
    call pmm_release
    test eax,eax
    jnz memory_failed
    mov edi,ROOT_PT
    call pmm_release
    test eax,eax
    jnz memory_failed
    mov edi,0x100001             ; strictly above 4 GiB
    mov esi,[pmm_limit]
    cmp esi,edi
    jbe .low
    call pmm_find
    test rax,rax
    jz memory_failed
    mov esi,high_page
    call log_hex
    jmp .page
.low:
    call pmm_alloc
.page:
    mov r12,rax
    mov rsi,rax
    mov edi,0x60000000
    mov edx,2
%ifdef TEST_RO
    xor edx,edx
%endif
    call vmm_map
    test eax,eax
    jz memory_failed
    mov edi,0x60000000
    mov qword [rdi],0x1234
    cmp qword [rdi],0x1234
    jne memory_failed
%ifdef TEST_NX
    mov byte [rdi],0xc3
    call rdi
%endif
    call vmm_unmap
    cmp rax,r12
    jne memory_failed
%ifdef TEST_PF
    mov edi,0x60000000
    mov rax,[rdi]
%endif
%ifdef TEST_UD
    ud2
%endif
    mov rdi,r12
    call pmm_release
    mov edi,0x100
    mov esi,4096
    call kmemalign
    test rax,rax
    jz memory_failed
    test eax,4095
    jnz memory_failed
    mov rdi,rax
    call kfree
    test eax,eax
    jz memory_failed
    mov rdi,-1
    call kmalloc
    test rax,rax
    jnz memory_failed
%ifdef TEST_HEAP
    mov r15d,20000
    mov r14,[pmm_free]
.cycle:
    mov edi,151
    call kmalloc
    test eax,eax
    jz memory_failed
    mov r12,rax
    mov edi,r15d
    and edi,8191
    inc edi
    call kmalloc
    test eax,eax
    jz memory_failed
    mov r13,rax
    mov edi,257
    call kmalloc
    mov rbx,rax
    mov rdi,r13
    call kfree
    mov rdi,r12
    call kfree
    mov rdi,rbx
    call kfree
    test eax,eax
    jz memory_failed
    mov rdi,rbx
    call kfree
    test eax,eax
    jnz memory_failed
    cmp qword [heap_used],0
    jne memory_failed
    cmp [pmm_free],r14
    jne memory_failed
    dec r15d
    jnz .cycle
    mov edi,0x800000
    call kmalloc
    test rax,rax
    jnz memory_failed
    mov edi,128
    call kmalloc
    test rax,rax
    jz memory_failed
    mov rdi,rax
    call kfree
    LOG heap_ok
%endif
%ifdef TEST_CORRUPT
    mov edi,1
    call kmalloc
    inc byte [rax-8]
    mov rdi,rax
    call kfree
%endif
    mov rax,[pmm_free]
    mov esi,free_pages_text
    call log_hex
    mov rax,[mem_reserved_end]
    mov esi,reserve_text
    call log_hex
    ret
high_page db 'High physical page=',0
heap_ok db '20000 heap cycles and OOM passed',0
free_pages_text db 'Free pages=',0
reserve_text db 'Reserved end=',0
