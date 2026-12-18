; MyOS native ELF64 programs. Build with NASM -f bin from project root.
; Use sections .text and .data. No dynamic linker is needed.
%ifndef MYOS_API
%define MYOS_API 1
BITS 64
DEFAULT REL
%ifndef MYOS_OSABI
    %define MYOS_OSABI 0xFA
%endif
%define SYS_read 0
%define SYS_write 1
%define SYS_open 2
%define SYS_close 3
%define SYS_getpid 39
%define SYS_exit 60
%define SYS_gettid 186
%define SYS_lseek 8
%define SYS_mmap 9
%define SYS_munmap 11
%define SYS_yield 24
%define SYS_nanosleep 35
%define SYS_getppid 110
%define SYS_clock_gettime 228
%define SYS_exit_group 231
%define SYS_thread_create 0x400
%define SYS_join 0x401
%define SYS_sleep 0x402
%define SYS_ticks 0x403
%define SYS_online_cpus 0x404
%define SYS_spawn 0x405
%define SYS_wait 0x406
%define SYS_sync_create 0x407
%define SYS_sync_wait 0x408
%define SYS_signal 0x409
%define SYS_condition_wait 0x40a
%define SYS_suspend 0x40b
%define SYS_resume 0x40c
%define SYS_set_priority 0x40d
%define SYS_affinity 0x40e
%define SYS_cpu_index 0x40f
%define SYS_window_open 0x410
%define SYS_window_write 0x411
%define SYS_send 0x412
%define SYS_receive 0x413
%define SYS_thread_tls 0x414
%define SYS_event_reset 0x415
%define SYNC_MUTEX 1
%define SYNC_SEMAPHORE 2
%define SYNC_EVENT 3
%define SYNC_COND 4
%define STDIN 0
%define STDOUT 1
%define STDERR 2

%macro image_start 1
    org 0x400000
    section .text
    __elf:
    db 0x7f,'ELF',2,1,1,MYOS_OSABI
    times 8 db 0
    dw 2,62
    dd 1
    dq %1,64,0
    dd 0
    dw 64,56,2,0,0,0
    dd 1,5
    dq 0,0x400000,0x400000
    dq __code_end-__elf,__code_end-__elf,4096
    dd 1,6
    dq __data_file,__data_base,__data_base
    dq __data_end-__data_start,__data_end-__data_start,4096
    times 4096-($-__elf) db 0
    section .data align=4096
    __data_start:
    section .text
    __data_file equ ((__code_end - __elf + 4095) & -4096)
    __data_base equ __data_file+0x400000
%endmacro

%macro image_end 0
    section .text
    __code_end:
    section .data
    db 0
    __data_end:
%endmacro

%macro write_stdout 2
    mov eax,SYS_write
    mov edi,STDOUT
    lea rsi,[rel %1]
    mov edx,%2
    syscall
%endmacro
%macro terminate 1
    mov edi,%1
    mov eax,SYS_exit
    syscall
    ud2
%endmacro
%endif
