%define MYOS_OSABI 0
%include "sdk/myos.inc"
image_start _start
_start:
%define WRITE_CALL 1
%define EXIT_CALL 60
%include "sdk/sum.inc"
section .data
image_end
