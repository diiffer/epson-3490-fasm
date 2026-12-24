format elf64
public _start
extrn grayscale
extrn threshold
include 'ppm.asm'
include 'workers.asm'

section '.data' writable
    process_error db 'Processing failed or cancelled', 10
    process_error_len = $ - process_error
    median_arg db 'median', 0
    usage db 'Usage: scan input.ppm output.pgm [0..255|median] [-j 1..8]', 10
    usage_len = $ - usage
    in_error db 'Cannot open or map input', 10
    in_error_len = $ - in_error
    bad_file db 'Expected one P6 image with maxval 255', 10
    bad_file_len = $ - bad_file
    out_error db 'Cannot create or write output (use a new path)', 10
    out_error_len = $ - out_error

section '.bss' writable
    image rq 1
    file_size rq 1
    count rq 1
    output rq 1
    out_size rq 1

section '.text' executable
_start:
    mov r12, [rsp]
    cmp r12, 3
    jb .usage
    cmp r12, 6
    ja .usage
    cmp r12, 4
    jbe .level
    mov rsi, [rsp + r12*8 - 8]
    cmp word [rsi], '-j'
    jne .usage
    cmp byte [rsi + 2], 0
    jne .usage
    mov rsi, [rsp + r12*8]
    call parse_arg
    jc .usage
    test eax, eax
    jz .usage
    cmp eax, MAX_WORKERS
    ja .usage
    mov [workers], rax
    sub r12, 2
.level:
    cmp r12, 3
    je .open
    mov rsi, [rsp + 32]
    mov rdi, median_arg
    mov ecx, 7
    push rsi
    repe cmpsb
    pop rsi
    jne .threshold
    mov dword [level], MEDIAN
    jmp .open
.threshold:
    call parse_arg
    jc .usage
    cmp eax, 255
    ja .usage
    mov [level], eax

.open:
    mov eax, 2
    mov rdi, [rsp + 16]
    xor esi, esi
    syscall
    test rax, rax
    js .input_error
    mov r12, rax

    mov eax, 8
    mov rdi, r12
    xor esi, esi
    mov edx, 2
    syscall
    test rax, rax
    jle .input_error
    mov [file_size], rax

    ; Исходный PPM доступен только для чтения
    mov eax, 9
    xor edi, edi
    mov rsi, [file_size]
    mov edx, 1
    mov r10d, 2
    mov r8, r12
    xor r9d, r9d
    syscall
    test rax, rax
    js .input_error
    mov [image], rax
    mov eax, 3
    mov rdi, r12
    syscall

    mov rsi, [image]
    mov rdi, rsi
    add rdi, [file_size]
    call parse_header
    jc .bad_file
    mov [pixels], rsi
    mov [count], rax

    ; Заголовок PGM и общий буфер по одному байту на пиксель
    sub rsi, [image]
    mov r12, rsi
    add rsi, rax
    mov [out_size], rsi
    mov eax, 9
    xor edi, edi
    mov edx, 3
    mov r10d, 21h           ; MAP_SHARED | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    syscall
    test rax, rax
    js .process_error
    mov [output], rax
    mov rdi, rax
    mov rsi, [image]
    mov rcx, r12
    rep movsb
    mov byte [rax + 1], '5'
    mov [gray], rdi

    call setup_signals
    jc .process_error
    cmp qword [workers], 0
    jne .parallel
    xor edi, edi
    mov rsi, [count]
    call process_pixels
    jmp .save
.parallel:
    call run_workers
.save:
    cmp byte [cancelled], 0
    jne .process_error
    mov eax, 2
    mov rdi, [rsp + 24]
    mov esi, 193            ; O_WRONLY | O_CREAT | O_EXCL
    mov edx, 0600o
    syscall
    test rax, rax
    js .output_error
    mov rdi, rax
    mov rsi, [output]
    mov rdx, [out_size]
.write:
    cmp byte [cancelled], 0
    jne .remove
    mov eax, 1
    syscall
    cmp rax, -4
    je .write
    test rax, rax
    jle .remove
    add rsi, rax
    sub rdx, rax
    jnz .write

    mov eax, 3
    syscall
    test rax, rax
    js .remove
    cmp byte [cancelled], 0
    jne .remove
    xor edi, edi
    jmp .exit

.remove:
    mov eax, 87
    mov rdi, [rsp + 24]
    syscall
.output_error:
    mov rsi, out_error
    mov edx, out_error_len
    jmp .error
.process_error:
    mov rsi, process_error
    mov edx, process_error_len
    jmp .error
.bad_file:
    mov rsi, bad_file
    mov edx, bad_file_len
    jmp .error
.input_error:
    mov rsi, in_error
    mov edx, in_error_len
    jmp .error
.usage:
    mov rsi, usage
    mov edx, usage_len
.error:
    mov eax, 1
    mov edi, 2
    syscall
    mov edi, 1
.exit:
    mov ebx, edi
    mov rdi, [output]
    test rdi, rdi
    jz .input
    mov rsi, [out_size]
    mov eax, 11
    syscall
.input:
    mov rdi, [image]
    test rdi, rdi
    jz .done
    mov rsi, [file_size]
    mov eax, 11
    syscall
.done:
    mov edi, ebx
    mov eax, 60
    syscall

parse_arg:
    mov rdi, rsi
.loop:
    cmp byte [rdi], 0
    je .parse
    inc rdi
    jmp .loop
.parse:
    call parse_uint
    jc .error
    cmp rsi, rdi
    jne .error
    ret
.error:
    stc
    ret
