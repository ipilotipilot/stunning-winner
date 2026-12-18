; One private page hierarchy per process. Kernel mappings remain supervisor.
; PDPT[0] has private PD (first two supervisor PDEs shared with BSP).
; PDPT[1] shares supervisor heap, display, LAPIC. PDPT[4] optional Mach-O.
build_proc dq 0
pt_zero:
    pushfq
    cli
    call pmm_table
    popfq
    test eax,eax
    jz .done
    mov rdi,rax
    mov rdx,rax
    xor eax,eax
    mov ecx,512
    rep stosq
    mov rax,rdx
.done:
    ret

; RBX process, returns CF on failure.
space_create:
    call pt_zero
    test rax,rax
    jz .fail
    mov [rbx+P_ROOT],rax
    call pt_zero
    test rax,rax
    jz .fail
    mov rdx,[rbx+P_ROOT]
    lea rcx,[rax+7]
    mov [rdx],rcx
    mov rdx,[abs ROOT_PT+0x1008]
    and dl,~4
    mov [rax+8],rdx
    ; A high-address executable must have kernel mappings even before
    ; allocating its first low page. Never import a kernel worker's PDEs.
    mov [build_proc],rbx
    mov edi,0x400000
    mov esi,1
    call user_pte
    test rax,rax
    jz .fail
    clc
    ret
.fail:
    stc
    ret

; RDI VA -> PTE in RAX, allocate intermediate tables if ESI=1.
user_pte:
    push r12
    push r13
    push r14
    mov r12,rdi
    mov r13d,esi
    mov rax,[build_proc]
    mov rax,[rax+P_ROOT]
    mov rax,[rax]
    and rax,-4096
    mov rdx,r12
    shr rdx,30
    lea r14,[rax+rdx*8]
    cmp qword [r14],0
    jne .pd
    test r13d,r13d
    jz .fail
    call pt_zero
    test eax,eax
    jz .fail
    lea rdx,[rax+7]
    mov [r14],rdx
    mov rdx,r12
    shr rdx,30
    jnz .pd
    mov rdx,[abs ROOT_PT+0x2000]
    mov [rax],rdx
    mov rdx,[abs ROOT_PT+0x2008]
    mov [rax+8],rdx
.pd:
    mov rax,[r14]
    and rax,-4096
    mov rdx,r12
    shr rdx,21
    and edx,511
    lea r14,[rax+rdx*8]
    cmp qword [r14],0
    jne .pt
    test r13d,r13d
    jz .fail
    call pt_zero
    test eax,eax
    jz .fail
    or eax,7
    mov [r14],rax
.pt:
    mov rax,[r14]
    and rax,-4096
    shr r12,12
    and r12d,511
    lea rax,[rax+r12*8]
    jmp .exit
.fail:
    xor eax,eax
.exit:
    pop r14
    pop r13
    pop r12
    ret

; SysV RDI base, RSI length, EDX rights (0 R, 1 RX, 2 RW).
; Only the BSP while all concurrent workloads have stopped. All addresses
; checked before walking. Allocation is rolled back on any mapping error.
user_map:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov rbx,[build_proc]
    mov r12,rdi
    mov r13,rsi
    mov r14d,edx
    test rbx,rbx
    jz .fail
    test edi,4095
    jnz .fail
    cmp edx,2
    ja .fail
    test rsi,rsi
    jz .fail
    cmp rsi,0x800000
    ja .fail
    add r13,4095
    and r13,-4096
    mov rax,[rbx+P_MEMORY]
    add rax,r13
    cmp rax,0x800000
    ja .fail
    cmp rdi,0x400000
    jb .fail
    lea rcx,[rdi+r13]
    cmp rcx,rdi
    jbe .fail
    cmp rcx,0x40000000
    jbe .range
    mov rax,0x100000000
    cmp rdi,rax
    jb .fail
    add rax,0x10000000
    cmp rcx,rax
    ja .fail
.range:
    mov ecx,[rbx+P_MCOUNT]
    cmp ecx,MAP_LIMIT
    jae .fail
    lea rdx,[rbx+P_MAP]
    lea r8,[r12+r13]
.overlap:
    test ecx,ecx
    jz .alloc
    mov rax,[rdx]
    cmp r8,rax
    jbe .next
    add rax,[rdx+8]
    cmp r12,rax
    jb .fail
.next:
    add rdx,MAP_BYTES
    dec ecx
    jmp .overlap
.alloc:
    mov rdi,r13
    mov esi,4096
    call kmemalign
    test rax,rax
    jz .fail
    mov r15,rax
    mov rdi,rax
    mov rcx,r13
    shr ecx,3
    xor eax,eax
    rep stosq
    xor ebp,ebp
.page:
    lea rdi,[r12+rbp]
    mov esi,1
    call user_pte
    test rax,rax
    jz .rollback
    push rax
    lea rdi,[r15+rbp]
    xor r11d,r11d
    call vmm_walk
    mov rdx,[rax]
    pop rdi
    btr rdx,63
    and rdx,-4096
    or rdx,5
    cmp r14d,1
    je .publish
    or rdx,[pte_nx]
    cmp r14d,2
    jne .publish
    or rdx,2
.publish:
    mov [rdi],rdx
    add ebp,4096
    cmp rbp,r13
    jb .page
    imul eax,[rbx+P_MCOUNT],MAP_BYTES
    lea rdi,[rbx+P_MAP+rax]
    mov [rdi],r12
    mov [rdi+8],r13
    mov [rdi+16],r15d
    mov [rdi+20],r14d
    inc dword [rbx+P_MCOUNT]
    add [rbx+P_MEMORY],r13
    mov rax,r15
    jmp .exit
.rollback:
    test ebp,ebp
    jz .release
    sub ebp,4096
    lea rdi,[r12+rbp]
    xor esi,esi
    call user_pte
    mov qword [rax],0
    jmp .rollback
.release:
    mov rdi,r15
    call kfree
.fail:
    xor eax,eax
.exit:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; RBX process, RDI pointer, RSI count, EDX=0 read,1 execute,2 write.
; Returns supervisor alias. Only a single region may contain the entire span.
user_span:
    mov ecx,[rbx+P_MCOUNT]
    lea r8,[rbx+P_MAP]
.next:
    test ecx,ecx
    jz .bad
    mov rax,rdi
    sub rax,[r8]
    jb .more
    cmp rax,[r8+8]
    jae .more
    mov r9,[r8+8]
    sub r9,rax
    cmp rsi,r9
    ja .bad
    test edx,edx
    jz .good
    cmp edx,[r8+20]
    jne .bad
.good:
    mov ecx,[r8+16]
    add rax,rcx
    ret
.more:
    add r8,MAP_BYTES
    dec ecx
    jmp .next
.bad:
    xor eax,eax
    ret

; RBX process, RDI exact mapping start, no task in user CR3 at this point.
user_drop:
    push rbp
    push r12
    push r13
    mov [build_proc],rbx
    mov ecx,[rbx+P_MCOUNT]
    lea rbp,[rbx+P_MAP]
.find:
    test ecx,ecx
    jz .miss
    cmp [rbp],rdi
    je .release
    add rbp,MAP_BYTES
    dec ecx
    jmp .find
.release:
    mov r12,rdi
    mov r13,[rbp+8]
    sub [rbx+P_MEMORY],r13
.pages:
    mov rdi,r12
    xor esi,esi
    call user_pte
    mov qword [rax],0
    add r12,4096
    sub r13,4096
    jnz .pages
    mov edi,[rbp+16]
    mov ecx,[rbp+8]
    shr ecx,3
    xor eax,eax
    rep stosq
    mov edi,[rbp+16]
    call kfree
    dec dword [rbx+P_MCOUNT]
    imul eax,[rbx+P_MCOUNT],MAP_BYTES
    lea rsi,[rbx+P_MAP+rax]
    mov rdi,rbp
    mov ecx,3
    rep movsq
    xor eax,eax
    jmp .exit
.miss:
    mov rax,-22
.exit:
    pop r13
    pop r12
    pop rbp
    ret

space_destroy:
    push rbp
    push r12
    push r13
    push r14
    push r15
.maps:
    cmp dword [rbx+P_MCOUNT],0
    je .tables
    mov rdi,[rbx+P_MAP]
    call user_drop
    jmp .maps
.tables:
    mov r15,[rbx+P_ROOT]
    test r15,r15
    jz .done
    mov r14,[r15]
    and r14,-4096
    jz .root
    xor r13d,r13d
.pdpt:
    mov r12,[r14+r13*8]
    and r12,-4096
    jz .more
    xor ebp,ebp
    test r13d,r13d
    jnz .pds
    mov ebp,2
.pds:
    mov rdi,[r12+rbp*8]
    and rdi,-4096
    jz .skip
    call pmm_release
.skip:
    inc ebp
    cmp ebp,512
    jb .pds
    mov rdi,r12
    call pmm_release
.more:
    add r13d,4
    cmp r13d,4
    jbe .pdpt
    mov rdi,r14
    call pmm_release
.root:
    mov rdi,r15
    call pmm_release
    mov qword [rbx+P_ROOT],0
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret
