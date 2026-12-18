; Exercise the validation function with scalar inputs; does not execute
; invalid memory accesses, alter permissions or use any third-party program.
p3_span_test_entry:
    mov edi,p2_native_demo
    mov esi,p2_native_end-p2_native_demo
    call kprocess_create
    test rax,rax
    jz p3_probe_fail
    mov r12,rax
    mov rdi,rax
    pushfq
    cli
    call kt_lookup
    mov r8,[rax+tcb.process]
%macro SPAN_TEST 4
    mov rsi,%1
    mov rcx,%2
    mov edx,%3
    call p3_user_span
%if %4 = 0
    test rax,rax
    jnz p3_probe_fail
%else
    mov rdi,[r8+%4]
    mov rbx,rsi
    and ebx,4095
    add rdi,rbx
    cmp rdi,rax
    jne p3_probe_fail
%endif
%endmacro
    SPAN_TEST UBASE,1,0,UPTEXT
    SPAN_TEST UBASE,p2_native_end-p2_native_demo,0,UPTEXT
    SPAN_TEST UBASE+p2_native_end-p2_native_demo-1,1,0,UPTEXT
    SPAN_TEST UBASE+p2_native_end-p2_native_demo-1,2,0,0
    SPAN_TEST UBASE,1,1,0
    SPAN_TEST UBASE+4*4096,1,0,0
    SPAN_TEST USTACK-4096,4096,1,UPSTACK
    SPAN_TEST USTACK-1,1,1,UPSTACK
    SPAN_TEST USTACK-1,2,0,0
    SPAN_TEST USTACK,1,0,0
    SPAN_TEST USTACK-32,0xffffffffffffffff,1,0
    SPAN_TEST 0xffffffffffffffff,4,0,0
    SPAN_TEST 0x100000,1,0,0
    SPAN_TEST USTACK-1,0,0,0
%unmacro SPAN_TEST 4
    popfq
    mov rdi,r12
    call kthread_join
    test eax,eax
    jz p3_probe_fail
    cmp edx,42
    jne p3_probe_fail
    mov rdi,r12
    call kthread_reap
    LOG p3_probe_ok
    xor eax,eax
    ret
p3_probe_fail:
    mov esi,p3_probe_err
    jmp panic
p3_probe_ok db 'P3: checked copy boundaries and rejections passed',0
p3_probe_err db 'P3: defensive ABI range test failed',0
