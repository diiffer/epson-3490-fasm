PIPELINE = 6
STEP_COUNT = 3
STEP_BINARY = 2
STEP_MEDIAN = 3
STEP_PAPER = 5

section '.bss' writable
    steps rb STEP_COUNT
    src_buf rq 1
    dst_buf rq 1

section '.text' executable
; Нули разрешены только в конце. В edx отмечаем уже встреченные коды.
check_steps:
    xor ecx, ecx
    xor edx, edx
.next:
    movzx eax, byte [steps + rcx]
    test eax, eax
    jz .end_list
    cmp eax, STEP_BINARY
    je .mark
    cmp eax, STEP_MEDIAN
    je .mark
    cmp eax, STEP_PAPER
    jne .error
.mark:
    bts edx, eax
    jc .error
    inc ecx
    cmp ecx, STEP_COUNT
    jb .next
    jmp .param
.end_list:
    test ecx, ecx
    jz .error
.pad:
    inc ecx
    cmp ecx, STEP_COUNT
    jae .param
    cmp byte [steps + rcx], 0
    jne .error
    jmp .pad
.param:
    bt edx, STEP_BINARY
    jc .ok
    cmp byte [param], 0
    jne .error
.ok:
    clc
    ret
.error:
    stc
    ret

; Gray8 уже готов. Второй буфер занимает начало освободившегося RGB.
run_pipeline:
    mov rax, [gray]
    mov [src_buf], rax
    mov rax, [pixels]
    mov [dst_buf], rax
    mov dword [level], CHAIN
    xor r15d, r15d          ; номер шага, наследуется при fork
.next:
    call run_workers
    cmp byte [cancelled], 0
    jne .done
    cmp byte [steps + r15], STEP_BINARY
    je .advance
    ; Соседние строки можно читать только после завершения всех полос
    mov rax, [src_buf]
    mov rdx, [dst_buf]
    mov [src_buf], rdx
    mov [dst_buf], rax
.advance:
    inc r15
    cmp r15, STEP_COUNT
    jae .done
    cmp byte [steps + r15], 0
    jne .next
.done:
    mov rax, [src_buf]
    mov [reply_ptr], rax
    ret

; rdi — начало полосы, rsi — длина в пикселях
process_step:
    cmp byte [steps + r15], STEP_BINARY
    je .binary
    mov rdx, rdi
    mov rcx, rsi
    mov rdi, [dst_buf]
    mov rsi, [src_buf]
    mov r8, [width]
    mov r9, [height]
    imul r9, r8
    cmp byte [steps + r15], STEP_PAPER
    je clean_paper

    ; Сохраняем рамку. Медиана читает соседей из общей копии Gray8.
    add rdi, rdx
    add rsi, rdx
    mov r10, rdi
    mov r11, rsi
    mov rax, rcx
    rep movsb
    add rdx, rax
    cmp rdx, r9
    jne .top
    sub rax, r8
.top:
    mov rdi, r10
    mov rsi, r11
    cmp rsi, [src_buf]
    jne .rows
    sub rax, r8
    jbe .done
    add rdi, r8
    add rsi, r8
.rows:
    sub rsi, r8
    xor edx, edx
    div r8
    mov rcx, rax
    mov rdx, r8
    jmp median3
.binary:
    add rdi, [src_buf]
    movzx edx, byte [param]
    jmp threshold
.done:
    ret
