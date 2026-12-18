; PMM. E820 types other than 1 take precedence. Two maps distinguish
; firmware/kernel reservations from owned pages and detect double free.
%define MAX_PAGES 0x200000
%define HEAP_BASE 0x40000000
%define HEAP_LIMIT 0x44000000
ram_bytes dq 0
pmm_total dq 0
pmm_free dq 0
pmm_limit dd 0
pmm_cursor dd 0
pmm_first dd 0
pmm_used dq 0
mem_reserved_end dq 0
pte_nx dq 0
pt_pages dq 5
vmm_count dq 0

memory_init:
    mov ebp,BI
    test dword [rbp+BI_EXT-BI],1<<20
    jz .map
    bts qword [pte_nx],63
.map:
    mov esi,E820
    mov ecx,[rbp+BI_MAP_COUNT-BI]
.highest:
    cmp dword [rsi+16],1
    jne .skip
    mov rax,[rsi+8]
    add [ram_bytes],rax
    add rax,[rsi]
    jc memory_failed
    shr rax,12
    cmp rax,MAX_PAGES
    jbe .bounded
    mov eax,MAX_PAGES
.bounded:
    cmp eax,[pmm_limit]
    jbe .skip
    mov [pmm_limit],eax
.skip:
    add esi,24
    loop .highest
    mov eax,[pmm_limit]
    add eax,63
    shr eax,6
    shl eax,3
    mov edi,kernel_end
    lea rdx,[rdi+rax]
    mov [pmm_used],rdx
    lea rdx,[rdx+rax+4095]
    and edx,-4096
    cmp edx,0x300000
    ja memory_failed
    mov [mem_reserved_end],rdx
    mov [rbp+RANGES-BI+32],rdi
    mov rax,rdx
    sub rax,rdi
    mov [rbp+RANGES-BI+40],rax
    mov dword [rbp+BI_RESERVED_N-BI],3
    mov ecx,eax
    xor eax,eax
    rep stosb
    shr edx,12
    mov [pmm_first],edx
    mov [pmm_cursor],edx
    cmp dword [pmm_limit],1024
    jbe .small
    mov dword [pmm_cursor],1024
.small:
    xor r8d,r8d
.pass:
    mov esi,E820
    mov ecx,[rbp+BI_MAP_COUNT-BI]
.range:
    cmp dword [rsi+16],1
    setne al
    cmp al,r8b
    jne .advance
    mov rax,[rsi]
    mov rdx,[rsi+8]
    add rdx,rax
    jc memory_failed
    test r8d,r8d
    jnz .reserved
    add rax,4095
    jmp .pages
.reserved:
    add rdx,4095
.pages:
    shr rax,12
    shr rdx,12
    mov edi,[pmm_first]
    cmp rax,rdi
    cmovb rax,rdi
    mov edi,[pmm_limit]
    cmp rdx,rdi
    cmova rdx,rdi
    mov edi,kernel_end
.mark:
    cmp rax,rdx
    jae .advance
    test r8d,r8d
    jnz .remove
    bts [rdi],rax
    jc .next
    inc qword [pmm_total]
    jmp .next
.remove:
    btr [rdi],rax
    jnc .next
    dec qword [pmm_total]
.next:
    inc rax
    jmp .mark
.advance:
    add esi,24
    dec ecx
    jnz .range
    inc r8d
    cmp r8d,2
    jb .pass
    mov rax,[pmm_total]
    mov [pmm_free],rax
    cmp rax,128
    jb memory_failed
    ; Non-executable identity pages outside the kernel image, where supported.
    mov eax,1
    mov edi,ROOT_PT+0x3000
    mov rsi,[pte_nx]
    mov ecx,file_end
.protect:
    mov edx,eax
    shl edx,12
    cmp edx,KERNEL_PHYS
    jb .nx
    cmp edx,ecx
    jb .more
.nx:
    or [rdi+rax*8],rsi
.more:
    inc eax
    cmp eax,1024
    jb .protect
    mov eax,stack_guard
    shr eax,12
    mov qword [rdi+rax*8],0   ; unmapped guard below the kernel stack
    mov edi,boot_task
    call context_activate
    ret

; SysV integer registers. Return physical address or zero.
pmm_alloc:
    pushfq
    cli
    call pmm_alloc_locked
    popfq
    ret
pmm_alloc_locked:
    mov edi,[pmm_cursor]
    mov esi,[pmm_limit]
    call pmm_find
    test rax,rax
    jnz .ok
    jmp pmm_table
.ok:
    ret
pmm_table:
    mov edi,[pmm_first]
    mov esi,1024
    cmp esi,[pmm_limit]
    cmova esi,[pmm_limit]
pmm_find:
    mov r8d,kernel_end
    mov r9,[pmm_used]
.next:
    cmp edi,esi
    jae .none
    bt [r8],rdi
    jnc .skip
    bts [r9],rdi
    jnc .found
.skip:
    inc edi
    jmp .next
.none:
    xor eax,eax
    ret
.found:
    dec qword [pmm_free]
    cmp [pmm_cursor],edi
    jne .address
    inc dword [pmm_cursor]
.address:
    mov eax,edi
    shl rax,12
    ret

pmm_release:
    pushfq
    cli
    call pmm_release_locked
    popfq
    ret
pmm_release_locked:
    xor eax,eax
    test edi,4095
    jnz .end
    shr rdi,12
    mov ecx,[pmm_limit]
    cmp rdi,rcx
    jae .end
    mov r8d,kernel_end
    bt [r8],rdi
    jnc .end
    mov r8,[pmm_used]
    btr [r8],rdi
    jnc .end
    inc qword [pmm_free]
    cmp edi,1024
    jae .cursor
    cmp dword [pmm_limit],1024
    ja .ok
.cursor:
    cmp edi,[pmm_cursor]
    jae .ok
    mov [pmm_cursor],edi
.ok:
    inc eax
.end:
    ret

; VMM: RDI canonical VA, RSI PA, RDX flags. Only supervisor mappings.
; Caller must own physical data pages. Lower four MiB are fixed direct map.
vmm_map:
    pushfq
    cli
    call vmm_map_locked
    popfq
    ret
vmm_map_locked:
    test esi,4095
    jnz vm_fail
    mov rax,rsi
    shr rax,52
    jnz vm_fail
    mov r10,rsi
    and edx,0x1a
    or r10,rdx
    or r10,1
    or r10,[pte_nx]
    mov r11d,1
    call vmm_walk
    test rax,rax
    jz vm_fail
    test byte [rax],1
    jnz vm_fail
    mov [rax],r10
    invlpg [rdi]
    inc qword [vmm_count]
    mov eax,1
    ret
vm_fail:
    xor eax,eax
    ret

; Return unmapped physical address. Empty intermediate tables are cached.
vmm_unmap:
    pushfq
    cli
    call vmm_unmap_locked
    popfq
    ret
vmm_unmap_locked:
    xor r11d,r11d
    call vmm_walk
    test rax,rax
    jz vm_fail
    xor edx,edx
    xchg [rax],rdx
    test dl,1
    jz vm_fail
    invlpg [rdi]
    dec qword [vmm_count]
    mov rax,rdx
    btr rax,63
    and rax,-4096
    ret

vmm_walk:
    mov rax,rdi
    shl rax,16
    sar rax,16
    cmp rax,rdi
    jne vm_fail
    cmp rdi,0x400000
    jb vm_fail
    test edi,4095
    jnz vm_fail
    mov rax,cr3
    mov ecx,39
.level:
    mov rdx,rdi
    shr rdx,cl
    and edx,511
    lea rdx,[rax+rdx*8]
    cmp ecx,12
    je .leaf
    mov rax,[rdx]
    test al,1
    jnz .exists
    test r11d,r11d
    jz vm_fail
    push rdi
    push rcx
    push rdx
    call pmm_table
    test rax,rax
    jz .failed
    mov rdi,rax
    mov rsi,rax
    xor eax,eax
    mov ecx,512
    rep stosq
    mov rax,rsi
    or al,3
    pop rdx
    pop rcx
    pop rdi
    mov [rdx],rax
    inc qword [pt_pages]
.exists:
    and rax,-4096
    sub ecx,9
    jmp .level
.failed:
    pop rdx
    pop rcx
    pop rdi
    ret
.leaf:
    mov rax,rdx
    ret

; Grow and shrink a contiguous virtual arena, returning physical pages on trim.
; RDI requested end, rounded up by this function. Returns EAX=1 on success.
heap_resize:
    push r12
    push r13
    push r14
    push r15
    lea r12,[rdi+4095]
    and r12,-4096
    mov r13,[heap_end]
    mov r14,r13
.grow:
    cmp r13,r12
    jae .trim
    call pmm_alloc
    test rax,rax
    jz .rollback
    mov r15,rax
    mov rsi,rax
    mov rdi,r13
    mov edx,2
    call vmm_map
    test eax,eax
    jnz .mapped
    mov rdi,r15
    call pmm_release
.rollback:
    mov r12,r14
    xor r14d,r14d
    jmp .trim
.mapped:
    add r13,4096
    jmp .grow
.trim:
    cmp r13,r12
    jbe .done
    sub r13,4096
    mov rdi,r13
    call vmm_unmap
    test rax,rax
    jz memory_failed
    mov rdi,rax
    call pmm_release
    test eax,eax
    jz memory_failed
    jmp .trim
.done:
    mov [heap_end],r13
    sub r13,HEAP_BASE
    mov [heap_size],r13
    xor eax,eax
    test r14,r14
    setnz al
    pop r15
    pop r14
    pop r13
    pop r12
    ret

heap_end dq HEAP_BASE
heap_size dq 0
heap_used dq 0
heap_peak dq 0
; Block: total extent, returned pointer (0 if free), requested bytes, checksum.
%define HMAGIC 0x386f51ac
heap_seal:
    mov rax,[rbx]
    xor rax,[rbx+8]
    xor rax,[rbx+16]
    xor rax,rbx
    xor rax,HMAGIC
    mov [rbx+24],rax
    ret
heap_check:
    mov rax,[rbx]
    test al,15
    jnz memory_failed
    cmp rax,32
    jb memory_failed
    add rax,rbx
    jc memory_failed
    cmp rax,[heap_end]
    ja memory_failed
    mov rax,[rbx]
    xor rax,[rbx+8]
    xor rax,[rbx+16]
    xor rax,rbx
    xor rax,HMAGIC
    cmp rax,[rbx+24]
    jne memory_failed
    ret
kmalloc:
    mov esi,16
kmemalign:
    pushfq
    cli
    call kmemalign_locked
    popfq
    ret
kmemalign_locked:
    xor eax,eax
    test rdi,rdi
    jz .bad
    cmp rdi,HEAP_LIMIT-HEAP_BASE-32
    ja .bad
    cmp rsi,4096
    ja .bad
    cmp esi,16
    jb .bad
    lea rdx,[rsi-1]
    test rdx,rsi
    jnz .bad
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12,rdi
    mov r13,rsi
    mov ebx,HEAP_BASE
.find:
    lea r14,[rbx+r13+31]
    mov rax,r13
    neg rax
    and r14,rax
    lea r15,[r14+r12+15]
    and r15,-16
    cmp r15,HEAP_LIMIT
    ja .fail
    cmp rbx,[heap_end]
    je .extend
    call heap_check
    cmp qword [rbx+8],0
    jne .next
    mov rax,[rbx]
    add rax,rbx
    cmp r15,rax
    jbe .split
    cmp rax,[heap_end]
    je .extend
.next:
    add rbx,[rbx]
    jmp .find
.extend:
    mov rdi,r15
    call heap_resize
    test eax,eax
    jz .fail
    mov rax,[heap_end]
    mov [rbx],rax
    sub [rbx],rbx
.split:
    sub rax,r15
    cmp rax,48
    jb .set
    mov [r15],rax
    mov qword [r15+8],0
    mov qword [r15+16],0
    mov [rbx],r15
    sub [rbx],rbx
    xchg rbx,r15
    call heap_seal
    xchg rbx,r15
.set:
    mov [rbx+8],r14
    mov [rbx+16],r12
    call heap_seal
    add [heap_used],r12
    mov rax,[heap_used]
    cmp rax,[heap_peak]
    jbe .ok
    mov [heap_peak],rax
.ok:
    mov rax,r14
    jmp .exit
.fail:
    xor eax,eax
.exit:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.bad:
    ret

kfree:
    pushfq
    cli
    call kfree_locked
    popfq
    ret
kfree_locked:
    push rbx
    push r12
    xor r12d,r12d
    mov ebx,HEAP_BASE
    test rdi,rdi
    jz .ok
.find:
    cmp rbx,[heap_end]
    jae .bad
    call heap_check
    cmp [rbx+8],rdi
    je .found
    mov r12,rbx
    add rbx,[rbx]
    jmp .find
.found:
    mov rax,[rbx+16]
    sub [heap_used],rax
    jc memory_failed
    mov qword [rbx+8],0
    mov qword [rbx+16],0
    test r12,r12
    jz .after
    cmp qword [r12+8],0
    jne .after
    mov rax,[rbx]
    mov rbx,r12
    add [rbx],rax
.after:
    mov r12,rbx
    add rbx,[rbx]
    cmp rbx,[heap_end]
    je .tail
    call heap_check
    cmp qword [rbx+8],0
    jne .merged
    mov rax,[rbx]
    add [r12],rax
.merged:
    mov rbx,r12
    add rbx,[r12]
    cmp rbx,[heap_end]
    jne .seal
.tail:
    mov rdi,r12
    and edi,4095
    cmp edi,4096-48
    ja .seal
    mov rdi,r12
    call heap_resize
    cmp [heap_end],r12
    je .ok
    mov rax,[heap_end]
    sub rax,r12
    mov [r12],rax
.seal:
    mov rbx,r12
    call heap_seal
.ok:
    mov eax,1
    jmp .return
.bad:
    xor eax,eax
.return:
    pop r12
    pop rbx
    ret

memory_failed:
    mov esi,mem_error
    jmp panic
mem_error db 'Memory integrity or allocation failure',0
%include "memory/check.asm"
