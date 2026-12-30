HEADER_SIZE = 24
GRAY16 = 9
PHOTOS = 14
RGB_INFO = 15
BOOK_FOLD = 16
PHOTO_BYTES = (1 + 16 * 5) * 4
RGB_BYTES = 3 * 256 * 4
MAX_INPUT = 128 * 1024 * 1024
TIMEOUT_MS = 5000

section '.bss' writable
    header rb 4
    version rb 1
    operation rb 1
    jobs rb 1
    param rb 1
    job_id rd 1
    cols rd 1
    rows rd 1
    length_bytes rd 1
    map_size rq 1
    result rd 8
    photo_data rb RGB_BYTES
    reply_ptr rq 1

section '.text' executable
handle_request:
    mov esi, header
    mov edx, HEADER_SIZE
    call receive_all
    jc .done
    cmp dword [header], 'SCAN'
    jne .invalid
    cmp byte [version], 2
    jne .invalid
    cmp byte [operation], BATCH
    je .mode
    cmp byte [operation], PIPELINE
    je .mode
    cmp byte [operation], 2
    je .mode
    cmp byte [param], 0
    jne .invalid
.mode:
    mov dword [level], -1
    cmp byte [operation], BATCH
    je .size
    cmp byte [operation], GRAY16
    je .size
    cmp byte [operation], BOOK_FOLD
    je .size
    cmp byte [operation], PHOTOS
    je .size
    cmp byte [operation], RGB_INFO
    je .size
    cmp byte [operation], HISTOGRAM
    je .size
    cmp byte [operation], PAGE_INFO
    je .size
    cmp byte [operation], 11
    je .size
    cmp byte [operation], 10
    je .size
    cmp byte [operation], PIPELINE
    je .size
    mov al, STEP_CONTRAST
    cmp byte [operation], OCR_PREP
    je .one_step
    mov al, STEP_PAPER
    cmp byte [operation], al
    jne .single
.one_step:
    mov [steps], al
    mov word [steps + 1], 0
    jmp .size
.single:
    cmp byte [operation], 1
    je .size
    cmp byte [operation], 3
    jne .threshold
    mov dword [level], MEDIAN
    jmp .size
.threshold:
    cmp byte [operation], 2
    jne .invalid
    movzx eax, byte [param]
    mov [level], eax
.size:
    movzx eax, byte [jobs]
    test eax, eax
    jz .invalid
    cmp eax, MAX_WORKERS
    ja .invalid
    mov [workers], rax
    mov eax, [cols]
    mov [width], rax
    mov ecx, [rows]
    mov [height], rcx
    cmp byte [operation], 10
    jb .multiply
    cmp eax, 1600
    ja .large
    cmp ecx, 1600
    ja .large
.multiply:
    ; Произведение двух uint32 помещается в 64 бита
    imul rax, rcx
    test rax, rax
    jz .invalid
    cmp rax, MAX_INPUT / 3
    ja .large
    mov r13, rax
    lea r14, [rax*3]
    cmp byte [operation], GRAY16
    jne .length
    add r14, r14
    cmp r14, MAX_INPUT
    ja .large
    add r13, r13
.length:
    cmp [length_bytes], r14d
    jne .invalid

    cmp byte [operation], BATCH
    je .steps
    cmp byte [operation], PIPELINE
    jne .allocate
.steps:
    mov esi, steps
    mov edx, STEP_COUNT
    call receive_all
    jc .done
    cmp byte [operation], BATCH
    jne .check
    cmp byte [steps], 0
    jne .check
    cmp word [steps + 1], 0
    jne .invalid
    cmp byte [param], 0
    jne .invalid
    jmp .allocate
.check:
    call check_steps
    jc .invalid
.allocate:
    ; Один mmap для RGB и серого, 8 или 16 бит на канал
    lea rsi, [r13 + r14]
    cmp byte [operation], BATCH
    jne .map
    add rsi, Q_BYTES
.map:
    mov [map_size], rsi
    mov eax, 9
    xor edi, edi
    mov edx, 3
    mov r10d, 21h
    mov r8, -1
    xor r9d, r9d
    syscall
    test rax, rax
    js .memory
    mov [pixels], rax
    lea rsi, [rax + r14]
    mov [gray], rsi
    lea rax, [rsi + r13]
    mov [queue_ptr], rax
    mov eax, 30000
    call set_timeout
    mov rsi, [pixels]
    mov rdx, r14
    call receive_all
    jc .free
    mov eax, 45000
    call set_timeout
    call run_workers
    cmp byte [cancelled], 0
    jne .failed
    cmp byte [operation], BATCH
    jne .filter
    cmp byte [steps], 0
    je .gray
    jmp .chain
.filter:
    cmp byte [operation], PIPELINE
    je .chain
    cmp byte [operation], OCR_PREP
    je .chain
    cmp byte [operation], STEP_PAPER
    jne .gray
.chain:
    call run_pipeline
    cmp byte [cancelled], 0
    jne .failed
    jmp .reply
.gray:
    mov rsi, [gray]
    mov [reply_ptr], rsi
    cmp byte [operation], 10
    jb .reply
    cmp byte [operation], PHOTOS
    je .photos
    cmp byte [operation], RGB_INFO
    je .rgb
    cmp byte [operation], HISTOGRAM
    jne .geometry
    mov edi, stats
    mov rdx, r13
    call build_histogram
    mov [suggestion], eax
    mov qword [reply_ptr], stats
    mov r13d, STATS_SIZE
    jmp .reply
.photos:
    mov edi, photo_data
    mov edx, [cols]
    mov ecx, [rows]
    call find_photos
    mov qword [reply_ptr], photo_data
    mov r13d, PHOTO_BYTES
    jmp .reply
.rgb:
    mov edi, photo_data
    mov rsi, [pixels]
    mov edx, r13d
    call rgb_histogram
    mov qword [reply_ptr], photo_data
    mov r13d, RGB_BYTES
    jmp .reply
.geometry:
    mov edi, result
    mov edx, [cols]
    mov ecx, [rows]
    cmp byte [operation], 11
    je .deskew
    cmp byte [operation], BOOK_FOLD
    je .fold
    call find_bounds
    cmp byte [operation], PAGE_INFO
    jne .metadata
    mov edi, result + 16
    mov rsi, [gray]
    mov edx, [cols]
    mov ecx, [rows]
    call find_slope
    mov rsi, [gray]
    mov ecx, r13d
    call is_blank
    mov [result + 20], eax
    mov qword [reply_ptr], result
    mov r13d, 24
    jmp .reply
.fold:
    call find_fold
    jmp .metadata
.deskew:
    call find_slope
.metadata:
    mov qword [reply_ptr], result
    mov r13d, 16
.reply:
    call trim_mapping
    mov eax, 30000
    call set_timeout
    mov byte [param], 0
    mov rax, [workers]
    mov [jobs], al
    mov [length_bytes], r13d
    mov esi, header
    mov edx, HEADER_SIZE
    call send_all
    jc .free
    mov rsi, [reply_ptr]
    mov rdx, r13
    call send_all
    jmp .free
.failed:
    mov al, 3
    call send_error
.free:
    mov eax, 11
    mov rdi, [pixels]
    mov rsi, [map_size]
    syscall
.done:
    ret
.invalid:
    mov al, 1
    jmp send_error
.large:
    mov al, 2
    jmp send_error
.memory:
    mov al, 3
send_error:
    mov dword [header], 'SCAN'
    mov byte [version], 2
    mov [param], al
    mov dword [length_bytes], 0
    mov esi, header
    mov edx, HEADER_SIZE
    jmp send_all

; rsi — буфер, rdx — длина. CF = 1 при разрыве или таймауте
receive_all:
    mov word [events], 1
    jmp transfer
send_all:
    mov word [events], 4
transfer:
    mov rbx, rsi
    mov rbp, rdx
.loop:
    cmp byte [shutdown_flag], 0
    jne .error
    call now_ms
    mov rdx, [deadline]
    sub rdx, rax
    jle .error
    mov eax, TIMEOUT_MS
    cmp rdx, rax
    cmova rdx, rax
    mov edi, client
    call poll_session
    cmp eax, -4
    je .loop
    test eax, eax
    jle .error
    mov edi, [client]
    mov rsi, rbx
    mov rdx, rbp
    xor r8d, r8d
    xor r9d, r9d
    mov r10d, 40h           ; MSG_DONTWAIT
    mov eax, 45             ; recvfrom
    cmp word [events], 1
    je .io
    or r10d, 4000h          ; MSG_NOSIGNAL
    mov eax, 44             ; sendto
.io:
    syscall
    cmp rax, -4
    je .loop
    cmp rax, -11
    je .loop
    test rax, rax
    jle .error
    add rbx, rax
    sub rbp, rax
    jnz .loop
    clc
    ret
.error:
    stc
    ret


; После wait всех детей оставляем только часть mmap с ответом.
; r13 — длина ответа, r14 — размер входного RGB.
trim_mapping:
    mov rdi, [pixels]
    cmp [reply_ptr], rdi
    je .first_buffer

    ; Ответ в Gray или в статическом буфере
    mov rsi, r14
    and rsi, -4096
    jz .done
    mov eax, 11             ; munmap
    syscall
    test rax, rax
    jnz .done
    add [pixels], rsi
    sub [map_size], rsi
    ret

.first_buffer:
    ; Цепочка оставила результат в начале RGB
    lea rdx, [r13 + 4095]
    and rdx, -4096
    mov rsi, [map_size]
    sub rsi, rdx
    jbe .done
    add rdi, rdx
    mov eax, 11
    syscall
    test rax, rax
    jnz .done
    mov [map_size], rdx
.done:
    ret
