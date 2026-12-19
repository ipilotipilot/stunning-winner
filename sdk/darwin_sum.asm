; Unsigned MH_EXECUTE, x86_THREAD_STATE64, no dyld or system libraries.
bits 64
default rel
org 0x100000000
header:
    dd 0xfeedfacf,0x01000007,3,2
    dd 3,endcmds-cmds,1,0
cmds:
    dd 0x19,72
    db '__PAGEZERO'
    times 6 db 0
    dq 0,0x100000000,0,0
    dd 0,0,0,0
    dd 0x19,72
    db '__TEXT'
    times 10 db 0
    dq header,4096,0,end_image-header
    dd 5,5,0,0
    dd 5,184,4,42
    times 16 dq 0
    dq _start
    times 4 dq 0
endcmds:
_start:
%define WRITE_CALL 0x2000004
%define EXIT_CALL 0x2000001
%include "sdk/sum.inc"
end_image:
