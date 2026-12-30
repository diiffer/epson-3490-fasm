PIPELINE = 6
OCR_PREP = 8
STEP_COUNT = 3
STEP_BINARY = 2
STEP_MEDIAN = 3
STEP_PAPER = 5
HISTOGRAM = 13
STEP_OTSU = 14
STEP_CONTRAST = 15
STEP_SAUVOLA = 16
STEP_INVERT = 22
STEP_AUTO = 23
STEP_BLEED = 25
BINS = 256
STATS_SIZE = (BINS + 2) * 4

section '.bss' writable
    stats rd BINS
    otsu_level rd 1
    suggestion rd 1
    contrast_lut rb BINS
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
    je .mark
    cmp eax, STEP_OTSU
    jb .error
    cmp eax, STEP_BLEED
    ja .error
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
    ; Общий порог и таблицу считаем до fork по результату предыдущего шага.
    mov al, [steps + r15]
    cmp al, STEP_AUTO
    je .histogram
    cmp al, STEP_OTSU
    je .histogram
    cmp al, STEP_CONTRAST
    jne .run
.histogram:
    mov edi, stats
    mov rsi, [src_buf]
    mov rdx, r13            ; число пикселей в кадре
    call build_histogram
    ; Профиль документа выбирает шаг отдельно для каждого листа.
    cmp byte [steps + r15], STEP_AUTO
    jne .selected
    test eax, eax
    jz .advance             ; однородный кадр уже готов в Gray8
    mov [steps + r15], al
.selected:
    cmp byte [steps + r15], STEP_CONTRAST
    jne .run
    mov edi, contrast_lut
    mov esi, stats
    cmp byte [operation], OCR_PREP
    jne .contrast
    mov edx, r13d
    call build_ocr
    jmp .run
.contrast:
    call build_contrast
.run:
    call run_workers
    cmp byte [cancelled], 0
    jne .done
    mov al, [steps + r15]
    cmp al, STEP_BINARY
    je .advance
    cmp al, STEP_OTSU
    je .advance
    cmp al, STEP_CONTRAST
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
    movzx eax, byte [steps + r15]
    cmp al, STEP_BINARY
    je .binary
    cmp al, STEP_OTSU
    je .otsu
    cmp al, STEP_CONTRAST
    je .contrast
    mov rdx, rdi
    mov rcx, rsi
    mov rdi, [dst_buf]
    mov rsi, [src_buf]
    mov r8, [width]
    mov r9, [height]
    imul r9, r8
    cmp al, STEP_SAUVOLA
    jae local_filter
    cmp al, STEP_PAPER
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
.contrast:
    add rdi, [src_buf]
.replace:
    movzx eax, byte [rdi]
    mov al, [contrast_lut + rax]
    mov [rdi], al
    inc rdi
    dec rsi
    jnz .replace
    ret
.otsu:
    mov edx, [otsu_level]
    jmp .apply
.binary:
    movzx edx, byte [param]
.apply:
    add rdi, [src_buf]
    jmp threshold
.done:
    ret
