section '.text' executable
; rsi — начало, rdi — конец. Результат: rsi — RGB, rax — число пикселей
parse_header:
    mov rax, rdi
    sub rax, rsi
    cmp rax, 3
    jb .error
    cmp word [rsi], 'P6'
    jne .error
    add rsi, 2
    call next_number
    jc .error
    test eax, eax
    jz .error
    mov [width], rax
    mov r8, rax
    call next_number
    jc .error
    test eax, eax
    jz .error
    mov [height], rax
    imul r8, rax
    jo .error
    call next_number
    jc .error
    cmp eax, 255
    jne .error

    ; После maxval пропускаем ровно один разделитель
    cmp rsi, rdi
    jae .error
    call is_space
    jne .error
    inc rsi
    imul rax, r8, 3
    jo .error
    mov rcx, rdi
    sub rcx, rsi
    cmp rax, rcx
    jne .error
    mov rax, r8
    clc
    ret
.error:
    stc
    ret

is_space:
    mov al, [rsi]
    cmp al, ' '
    je .done
    sub al, 9
    cmp al, 4
    ja .done
    xor eax, eax
.done:
    ret

next_number:
    cmp rsi, rdi
    jae .error
    call is_space
    jne .error
.skip:
    inc rsi
    cmp rsi, rdi
    jae .error
    call is_space
    je .skip
    cmp byte [rsi], '#'
    jne parse_uint
.comment:
    inc rsi
    cmp rsi, rdi
    jae .error
    cmp byte [rsi], 10
    je .skip
    cmp byte [rsi], 13
    jne .comment
    jmp .skip
.error:
    stc
    ret

; Читаем беззнаковое 32-битное число. CF = 1 при ошибке
parse_uint:
    xor eax, eax
    mov rcx, rsi
.loop:
    cmp rsi, rdi
    jae .done
    movzx edx, byte [rsi]
    sub edx, '0'
    cmp edx, 9
    ja .done
    imul rax, rax, 10
    add rax, rdx
    mov rdx, rax
    shr rdx, 32
    jnz .error
    inc rsi
    jmp .loop
.done:
    cmp rcx, rsi
    je .error
    clc
    ret
.error:
    stc
    ret
