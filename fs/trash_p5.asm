%if STAGE >= 5
%define MYOS_P5_MYFS_TRASH 1
%endif
; MyFS3 single-owner reversible regular-file Trash. No user:/ writes.
; Byte 1 is reserved in the original 64-byte entry and zero in earlier images.
; All mirrored directory allocation + the file's parent/flag change use the
; same inactive metadata bank. No file data or data-cluster chains are changed.
TR_FLAG equ 1
TR_DIR  equ 0x54
TR_FILE equ 0x74
section .bss
alignb 4
tr_id resd 1
tr_cur resd 1
tr_next resd 1
tr_path resb FS_PATH
section .text

; CF=0 when canonical path ESI is /.Trash or begins with /.Trash/.
tr_prefix:
    cmp dword [rsi],'/.Tr'
    jne .no
    cmp word [rsi+4],'as'
    jne .no
    cmp byte [rsi+6],'h'
    jne .no
    cmp byte [rsi+7],0
    je .yes
    cmp byte [rsi+7],'/'
    je .yes
.no:
    stc
    ret
.yes:
    clc
    ret

; Within a fs_begin transaction, find/create one mirror directory under EAX.
; Refuse to adopt an existing user-created .Trash or unrelated entry.
tr_directory:
    push rax
    call fs_lookup
    jc .missing
    add rsp,8
    call fs_entry
    jc .end
    cmp byte [rbx+FE_KIND],2
    jne tr_invalid
    cmp byte [rbx+TR_FLAG],TR_DIR
    jne tr_invalid
    clc
.end:
    ret
.missing:
    pop rax
    cmp dword [fs_error],fs_msg_missing
    jne .fail
    mov [fs_parent],eax              ; fs_lookup left the checked component
    mov byte [fs_new_kind],2
    call fs_allocate
    jc .end
    mov byte [rbx+TR_FLAG],TR_DIR
    clc
    ret
.fail:
    stc
    ret
tr_invalid:
    mov dword [fs_error],tr_msg_invalid
    stc
    ret

; EAX=id. fs_enter preserves ordinary kernel caller registers except RAX.
fs_trash_put:
    fs_enter
    mov [tr_id],eax
    call fs_file_entry
    jc fs_return
    mov edi,tr_path
    call fs_path
    jc fs_return
    mov esi,tr_path
    call tr_prefix
    jnc .invalid
    call fs_begin
    jc fs_return
    xor eax,eax
    mov esi,tr_root_name
    call tr_directory
    jc fs_abort
    mov [tr_cur],eax
    mov esi,tr_path+1
.segment:
    mov edi,esi
.scan:
    cmp byte [rdi],0
    je .leaf
    cmp byte [rdi],'/'
    je .dir
    inc edi
    jmp .scan
.dir:
    mov byte [rdi],0
    inc edi
    mov [tr_next],edi
    mov eax,[tr_cur]
    call tr_directory
    jc fs_abort
    mov [tr_cur],eax
    mov esi,[tr_next]
    jmp .segment
.leaf:
    mov eax,[tr_cur]
    call fs_destination              ; validates final leaf and forbids overwrite
    jc fs_abort
    mov eax,[tr_id]
    call fs_entry
    jc fs_abort
    call fs_set_name
    mov byte [rbx+TR_FLAG],TR_FILE
    call fs_commit                   ; includes full resulting path-length check
    jmp fs_return
.invalid:
    call tr_invalid
    jmp fs_return

fs_trash_restore:
    fs_enter
    mov [tr_id],eax
    call fs_file_entry
    jc fs_return
    cmp byte [rbx+TR_FLAG],TR_FILE
    jne .invalid
    mov edi,tr_path
    call fs_path
    jc fs_return
    mov esi,tr_path
    call tr_prefix
    jc .invalid
    cmp byte [rsi+7],'/'
    jne .invalid
    add esi,7                         ; /.Trash/dir/file -> /dir/file
    call tr_prefix
    jnc .invalid
    call fs_begin
    jc fs_return
    xor eax,eax
    call fs_destination               ; also refuses missing original parent
    jc fs_abort
    mov eax,[tr_id]
    call fs_entry
    jc fs_abort
    call fs_set_name
    mov byte [rbx+TR_FLAG],0
    call fs_commit
    jmp fs_return
.invalid:
    call tr_invalid
    jmp fs_return

; Return the authentic Trash root ID (lazy creation). No generation churn on open.
fs_trash_root:
    fs_enter
    xor eax,eax
    mov esi,tr_root_name
    call fs_lookup
    jc .new
    call fs_entry
    jc fs_return
    cmp byte [rbx+FE_KIND],2
    jne .bad
    cmp byte [rbx+TR_FLAG],TR_DIR
    jne .bad
    clc
    jmp fs_return
.new:
    cmp dword [fs_error],fs_msg_missing
    jne .bad
    call fs_begin
    jc fs_return
    xor eax,eax
    mov esi,tr_root_name
    call tr_directory
    jc fs_abort
    call fs_commit
    jmp fs_return
.bad:
    call tr_invalid
    jmp fs_return
tr_root_name db '.Trash',0
tr_msg_invalid db 'Not a valid Trash item or protected Trash path',0
