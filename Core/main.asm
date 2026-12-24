format elf64
public _start
extrn grayscale
extrn threshold
include 'ppm.asm'

section '.data' writable
    usage db 'Usage: scan input.ppm output.pgm [0..255]', 10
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
    pixels rq 1
    count rq 1
    level rd 1

section '.text' executable
_start:
    cmp qword [rsp], 3
    je .open
    cmp qword [rsp], 4
    jne .usage
    mov rsi, [rsp + 32]
    mov rdi, rsi
.find_end:
    cmp byte [rdi], 0
    je .level
    inc rdi
    jmp .find_end
.level:
    call parse_uint
    jc .usage
    cmp eax, 255
    ja .usage
    cmp rsi, rdi
    jne .usage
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

    ; Изменения в MAP_PRIVATE не затрагивают исходный файл
    mov eax, 9
    xor edi, edi
    mov rsi, [file_size]
    mov edx, 3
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

    ; После преобразования каждый пиксель занимает один байт
    mov rdi, rsi
    mov rdx, rax
    call grayscale
    cmp qword [rsp], 3
    je .save
    mov rdi, [pixels]
    mov rsi, [count]
    mov edx, [level]
    call threshold

.save:
    mov rsi, [image]
    mov byte [rsi + 1], '5'
    mov eax, 2
    mov rdi, [rsp + 24]
    mov esi, 193            ; O_WRONLY | O_CREAT | O_EXCL
    mov edx, 0600o
    syscall
    test rax, rax
    js .output_error
    mov rdi, rax
    mov rsi, [image]
    mov rdx, [pixels]
    sub rdx, rsi
    add rdx, [count]
.write:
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
    mov eax, 11
    mov rdi, [image]
    mov rsi, [file_size]
    syscall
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
    mov eax, 60
    syscall
