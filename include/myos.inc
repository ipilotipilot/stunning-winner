%include "include/boot.inc"
%macro pusha 0
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
%endmacro
%macro popa 0
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
%endmacro
%define FS_MAX   256
%define FS_NAME  47
%define FS_PATH  256
%define FS_CAP   8192

%define APP_FILES   0
%define APP_EDITOR  1
%define APP_TERM    2
%define APP_ABOUT   3
%define APP_SETTINGS 4
%define APP_COUNT   5
%define NONE        255

%define C_WHITE     0
%define C_INK       1
%define C_MUTED     2
%define C_ACCENT    3
%define C_LIGHT     4
%define C_LINE      5
%define C_RED       6
%define C_GREEN     7
%define C_PAPER     8
%define C_BLUE      9
%define C_DARK      10
%define C_SKY       11
%define C_LAKE      12
%define C_DEEP      13
%define C_GOLD      14
%define C_SHADOW    15
%define C_LILAC     16
%define C_AQUA      17
%define C_WAVE      18
%define C_CORAL     19
%define C_YELLOW    20
%define C_MINT      21

%macro RECT 5
    mov eax, %1
    mov ebx, %2
    mov ecx, %3
    mov edx, %4
    mov edi, %5
    call fill_rect
%endmacro
%macro TEXT 4
    mov eax, %1
    mov ebx, %2
    mov esi, %3
    mov edi, %4
    call draw_text
%endmacro
%macro BUTTON 4
    mov eax, %1
    mov ebx, %2
    mov ecx, %3
    mov esi, %4
    call draw_button
%endmacro
%macro LOG 1
    push rsi
    mov esi, %1
    call serial_log
    pop rsi
%endmacro
%if STAGE >= 5
%define RUNTIME 1
%define RT_VFS 1
%ifndef NATIVE_ONLY
%define RUNTIME_COMPAT 1
%endif
%ifndef AP_VERIFY_P5
%ifndef RUNTIME_UP
%define RT_SMP 1
%endif
%endif
%include "include/process.inc"
%endif
