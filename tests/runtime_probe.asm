; Test-only ingress for an externally assembled ELF. The same rt_start and
; scheduler are used by production file launch. Never compiled by default.
align 8
rt_test_image:
    incbin "test.elf"
rt_test_end:
%ifndef PROBE_COPIES
%define PROBE_COPIES 1
%endif
rt_probe:
    cmp byte [.stage],2
    je .return
    cmp byte [.stage],0
    jne .wait
    mov byte [.stage],1
    pusha
    mov rax,[pmm_free]
    mov [.before],rax
    mov rax,[heap_end]
    mov [.heap],rax
    mov r13d,PROBE_COPIES
.start:
    mov edi,rt_test_image
    mov esi,rt_test_end-rt_test_image
    mov edx,.name
    xor ecx,ecx
    xor r8d,r8d
    xor r9d,r9d
    call rt_start
    test eax,eax
    jz .bad
    mov edi,eax
    mov esi,.pid
    call log_hex
    call rt_pid
    mov rax,[rax+P_ROOT]
    mov esi,.root
    call log_hex
    dec r13d
    jnz .start
    popa
    ret
.bad:
    mov esi,[rt_last_error]
    call serial_log
    LOG .no
    mov byte [.stage],2
    popa
    ret
.wait:
    cmp dword [rt_count],0
    jne .return
    mov byte [.stage],2
    pusha
    xor ebx,ebx
.results:
    imul eax,ebx,DEAD_SIZE
    mov eax,[rt_dead+rax+8]
    mov esi,.code
    call log_hex
    inc ebx
    cmp ebx,PROBE_COPIES
    jb .results
    mov rax,[rt_preemptions]
    mov esi,.pre
    call log_hex
    mov eax,[rt_max_parallel]
    mov esi,.par
    call log_hex
    mov eax,[rt_parallel_mask]
    mov esi,.mask
    call log_hex
    mov rax,[.before]
    sub rax,[pmm_free]
    mov esi,.delta
    call log_hex
    mov rax,[heap_end]
    sub rax,[.heap]
    mov esi,.grow
    call log_hex
    LOG .ok
    popa
.return:
    ret
.stage db 0
.before dq 0
.heap dq 0
.name db 'probe',0
.pid db 'TEST PID=',0
.root db 'TEST CR3=',0
.code db 'TEST code=',0
.pre db 'TEST preempt=',0
.par db 'TEST simultaneous=',0
.mask db 'TEST CPU mask=',0
.delta db 'TEST pages=',0
.grow db 'TEST heap=',0
.ok db 'TEST complete',0
.no db 'TEST rejected',0
