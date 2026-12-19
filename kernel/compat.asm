; Per-process compatibility profiles share the native scheduler, private
; page tables, validation and descriptors. No host service is involved.
%macro WIN_EXPORT 2
    dd win_name_%1,%2
%endmacro
align 4
win_exports:
    WIN_EXPORT GetStdHandle,win_std
    WIN_EXPORT WriteFile,win_write
    WIN_EXPORT WriteConsoleA,win_write
    WIN_EXPORT ReadFile,win_read
    WIN_EXPORT CreateFileA,win_open
    WIN_EXPORT CloseHandle,win_close
    WIN_EXPORT ExitProcess,win_exit
    WIN_EXPORT ExitThread,win_thread_exit
    WIN_EXPORT GetCurrentProcessId,win_pid
    WIN_EXPORT GetCurrentThreadId,win_tid
    WIN_EXPORT GetTickCount,win_ticks32
    WIN_EXPORT GetTickCount64,win_ticks
    WIN_EXPORT Sleep,win_sleep
    WIN_EXPORT GetLastError,win_error
    WIN_EXPORT SetLastError,win_set_error
    WIN_EXPORT GetModuleHandleA,win_module
    WIN_EXPORT LoadLibraryA,win_load
    WIN_EXPORT GetProcAddress,win_proc
    WIN_EXPORT VirtualAlloc,win_alloc
    WIN_EXPORT VirtualFree,win_free
    WIN_EXPORT CreateThread,win_thread
    WIN_EXPORT WaitForSingleObject,win_wait
WIN_COUNT equ ($-win_exports)/8
%unmacro WIN_EXPORT 2
%macro NAMES 1-*
%rep %0
    %defstr __n %1
win_name_%1 db __n,0
    %rotate 1
%endrep
%endmacro
NAMES GetStdHandle,WriteFile,WriteConsoleA,ReadFile,CreateFileA,CloseHandle,ExitProcess,ExitThread
NAMES GetCurrentProcessId,GetCurrentThreadId,GetTickCount,GetTickCount64,Sleep,GetLastError,SetLastError
NAMES GetModuleHandleA,LoadLibraryA,GetProcAddress,VirtualAlloc,VirtualFree,CreateThread,WaitForSingleObject
%unmacro NAMES 1-*

; Win64 volatile RCX was moved into R10 by the import stub. All remaining
; arguments are fetched from the frame, including the 32-byte shadow space.
win_service:
    cmp rax,60
    jne .api
    mov rcx,[rbp+F_RIP]
    sub rcx,USER_VENEER
    cmp rcx,rt_return_end-rt_return
    jae rt_nosys
    jmp rt_exit_thread
.api:
    sub rax,PE_CALL
    cmp rax,WIN_COUNT
    jae rt_nosys
    imul ecx,eax,PE_STRIDE
    add ecx,FMT_DLL_BASE+10
    cmp [rbp+F_RIP],rcx
    jne rt_nosys
    mov rdi,[rbp+F_R10]
    mov rsi,[rbp+F_RDX]
    mov rdx,[rbp+F_R8]
    mov eax,[win_exports+rax*8+4]
    jmp rax
win_pid:
    mov eax,[rbx+P_PID]
    ret
win_tid:
    mov eax,[r12+T_ID]
    ret
win_exit:
    jmp rt_kill
win_thread_exit:
    jmp rt_exit_thread
win_error:
    mov eax,[r12+T_LAST_ERROR]
    ret
win_set_error:
    mov [r12+T_LAST_ERROR],edi
    jmp rt_ok
win_invalid:
    mov dword [r12+T_LAST_ERROR],87
    jmp rt_ok
win_bad_handle:
    mov dword [r12+T_LAST_ERROR],6
    jmp rt_ok
win_denied:
    mov dword [r12+T_LAST_ERROR],5
    jmp rt_ok
win_true:
    mov eax,1
    ret
win_std:
    cmp edi,-10
    je .input
    cmp edi,-11
    je win_true
    cmp edi,-12
    jne .bad
    mov eax,2
    ret
.input:
    mov eax,0x10000
    ret
.bad:
    mov dword [r12+T_LAST_ERROR],6
    mov rax,-1
    ret

; Obtain argument 5 or later as one immutable span. Carry on failure.
win_extra:
    mov rdi,[rbp+F_RSP]
    add rdi,40
    jc .bad
    xor edx,edx
    call user_span
    test eax,eax
    jz .bad
    clc
    ret
.bad:
    stc
    ret
win_read:
    mov r14d,1
    jmp win_io
win_write:
    xor r14d,r14d
win_io:
    mov esi,8
    call win_extra
    jc win_invalid
    cmp qword [rax],0               ; synchronous I/O only
    jne win_invalid
    mov rdi,[rbp+F_R9]
    mov esi,4
    mov edx,U_W
    call user_span
    test eax,eax
    jz win_invalid
    mov r15,rax
    mov dword [rax],0
    mov rdi,[rbp+F_R10]
    mov rsi,[rbp+F_RDX]
    mov edx,[rbp+F_R8]
    test r14d,r14d
    jz .write
    cmp rdi,0x10000
    jne .read
    xor edi,edi
.read:
    call rt_read
    jmp .result
.write:
    call rt_write
.result:
    test rax,rax
    js win_bad_handle
    mov [r15],eax
    jmp win_true
win_open:
    mov esi,24
    call win_extra
    jc .fail
    mov edx,[rax]
    mov rdi,[rbp+F_R10]
    xor esi,esi
    cmp edx,3
    je .read
    cmp edx,2
    jne .fail
    test dword [rbp+F_RDX],0x40000000
    jz .fail
    mov esi,0x241
    jmp .open
.read:
    test dword [rbp+F_RDX],0x80000000
    jz .fail
.open:
    call rt_open
    test rax,rax
    jns .end
.fail:
    mov dword [r12+T_LAST_ERROR],5
    mov rax,-1
.end:
    ret
win_close:
    mov rax,rdi
    shr rax,32
    cmp rax,1
    je .thread
    call rt_close
    test rax,rax
    js win_bad_handle
    jmp win_true
.thread:
    mov edi,edi
    call rt_tid
    test eax,eax
    jz win_bad_handle
    cmp [rax+T_PROC],ebx
    jne win_bad_handle
    mov dword [rax+T_DETACHED],1
    cmp dword [rax+T_STATE],TERMINATED
    jne win_true
    mov dword [rax+T_REAP],1
    jmp win_true
win_ticks32:
    call win_ticks
    mov eax,eax
    ret
win_ticks:
    imul rax,[ticks],1000/TIMER_HZ
    ret
win_sleep:
    mov eax,edi
    add rax,1000/TIMER_HZ-1
    mov ecx,1000/TIMER_HZ
    xor edx,edx
    div rcx
    mov rdi,rax
    jmp rt_sleep

win_module:
    mov eax,FMT_WIN_BASE
    test rdi,rdi
    jz .end
    call rt_cstring
    test eax,eax
    jz win_invalid
    mov esi,eax
    mov edi,pe_kernel_name
    call term_equal
    je win_kernel_handle
    lea rdi,[rbx+P_DLL_NAME]
    call term_equal
    jne win_nodll
    mov rax,[rbx+P_DLL]
.end:
    ret
win_load:
    call rt_cstring
    test eax,eax
    jz win_invalid
    mov esi,eax
    mov edi,pe_kernel_name
    call term_equal
    je win_kernel_handle
    mov rdi,rsi
    call pe_dll_open
    test eax,eax
    jz win_nodll
    ret
win_kernel_handle:
    mov eax,FMT_DLL_BASE
    ret
win_nodll:
    mov dword [r12+T_LAST_ERROR],126
    jmp rt_ok
win_proc:
    mov r13,rdi
    mov rdi,rsi
    call rt_cstring
    test eax,eax
    jz win_invalid
    mov esi,eax
    cmp r13,FMT_DLL_BASE
    jne .lib
    call pe_kernel_proc
    jmp .test
.lib:
    cmp r13,PE_DLL_VA
    jne win_bad_handle
    mov edi,eax
    call pe_dll_symbol
.test:
    test eax,eax
    jnz .ok
    mov dword [r12+T_LAST_ERROR],127
.ok:
    ret

win_alloc:
    cmp edx,0x3000
    jne win_invalid
    cmp dword [rbp+F_R9],4          ; PAGE_READWRITE
    jne win_denied
    mov edx,3
    mov qword [rbp+F_R10],0x22
    mov qword [rbp+F_R9],0
    call rt_mmap
    test rax,rax
    js win_invalid
    ret
win_free:
    cmp edx,0x8000
    jne win_invalid
    test rsi,rsi
    jnz win_invalid
    mov esi,1
    mov edx,U_W
    call user_span
    test eax,eax
    jz win_invalid
    mov rsi,[r8+8]
    call rt_munmap
    test eax,eax
    jnz win_invalid
    jmp win_true
win_thread:
    test rdi,rdi
    jnz win_invalid
    cmp rsi,USTACK_BYTES
    ja win_invalid
    mov esi,16
    call win_extra
    jc win_invalid
    cmp dword [rax],0
    jne win_invalid
    mov rdi,[rax+8]
    xor r14d,r14d
    test rdi,rdi
    jz .start
    mov esi,4
    mov edx,U_W
    call user_span
    test eax,eax
    jz win_invalid
    mov r14d,eax
.start:
    mov rdi,[rbp+F_R8]
    mov rsi,[rbp+F_R9]
    mov edx,1
    call rt_thread_new
    test eax,eax
    jz win_invalid
    mov rdx,[rdx+T_FRAME]
    mov rcx,[rbp+F_R9]
    mov [rdx+F_RCX],rcx
    test r14d,r14d
    jz .id
    mov [r14],eax
.id:
    bts rax,32
    ret
win_wait:
    cmp esi,-1
    jne .bad
    mov rax,rdi
    shr rax,32
    cmp rax,1
    jne .bad
    mov edi,edi
    call rt_tid
    test eax,eax
    jz .bad
    cmp [rax+T_PROC],ebx
    jne .bad
    cmp rax,r12
    je .bad
    cmp dword [rax+T_DETACHED],0
    jne .bad
    cmp dword [rax+T_STATE],TERMINATED
    je rt_ok
    mov dword [r12+T_WAIT],W_WINTHREAD
    mov [r12+T_KEY],edi
    mov dword [r12+T_STATE],BLOCKED
    jmp rt_ok
.bad:
    mov dword [r12+T_LAST_ERROR],6
    mov eax,-1
    ret

%include "kernel/posix.asm"
