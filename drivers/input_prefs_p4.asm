; MyFS3 file "INP4" + layout [0,1] + shortcuts [1..3] + gain [1..3]. Runs only on the
; desktop thread; the IRQ handler never writes settings or touches the disk.
; A missing/corrupt record means defaults; never overwrite a foreign file.
input_record  db 'INP4',0,3,2
input_path    db '/.myos-input.p4',0
input_loaded  times 8 db 0
input_read_record:
    xor eax,eax
    mov esi,input_path
    call fs_lookup
    jc .end
    mov edi,input_loaded
    mov ecx,7                      ; fs_read_large appends one extra NUL
    call fs_read_large
    jc .end
    cmp eax,7
    jne .bad
    cmp dword [input_loaded],'INP4'
    jne .bad
    cmp byte [input_loaded+4],1
    ja .bad
    mov al,[input_loaded+6]
    dec al
    cmp al,2
    ja .bad
    mov al,[input_loaded+5]
    dec al
    cmp al,2
    ja .bad
    clc
.end:
    ret
.bad:
    stc
    ret
input_load_prefs:
    pusha
    cmp dword [fs_active],0
    je .end
    call input_read_record
    jc .end
    mov al,[input_loaded+4]
    mov [russian],al
    mov al,[input_loaded+5]
    mov [input_shortcuts],al
    mov al,[input_loaded+6]
    mov [input_pointer_gain],al
.end:
    popa
    ret
input_save_prefs:
    pusha
    cmp dword [fs_active],0
    je .end
    cmp byte [fs_readonly],0
    jne .end
%if STAGE >= 5
    cmp byte [ins_media],0         ; never modify the graphical setup medium
    jne .end
%endif
    mov al,[russian]
    mov [input_record+4],al
    mov al,[input_shortcuts]
    mov [input_record+5],al
    mov al,[input_pointer_gain]
    mov [input_record+6],al
    xor eax,eax
    mov esi,input_path
    call fs_lookup
    jc .new
    push rax
    call input_read_record         ; verify before replacing a same-name file
    pop rax
    jc .end
    mov esi,input_record
    mov ecx,7
    call fs_write
    jmp .end
.new:
    cmp dword [fs_error],fs_msg_missing
    jne .end
    xor eax,eax
    mov esi,input_path
    mov edi,input_record
    mov ecx,7
    call fs_save_new
.end:
    popa
    ret
