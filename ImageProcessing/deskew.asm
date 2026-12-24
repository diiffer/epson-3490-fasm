format elf64
public find_slope

MAX_POINTS = 32768
BINS = 2240
MAX_K = 90

section '.bss' writable
    points rd 2 * MAX_POINTS
    freq rd BINS
    best rd 1
    zero_score rd 1

section '.text' executable
; rdi — результат, rsi — Gray8, edx — ширина, ecx — высота до 1600
find_slope:
    mov qword [rdi], 0
    mov qword [rdi + 8], 0
    cmp ecx, 2
    jb .done
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r8d, edx
    mov r9d, ecx

    ; Выбираем перепады яркости между соседними строками
    mov eax, edx
    shr eax, 9
    inc eax
    mov r11d, eax
    xor r10d, r10d
    mov edi, 1
.row:
    xor ecx, ecx
    lea rdx, [rsi + r8]
.col:
    ; Разность считаем со знаком в 32 битах
    movzx eax, byte [rdx + rcx]
    movzx r13d, byte [rsi + rcx]
    sub eax, r13d
    add eax, 31
    cmp eax, 62
    jbe .next
    mov [points + r10*8], ecx
    mov [points + r10*8 + 4], edi
    inc r10d
    cmp r10d, MAX_POINTS
    je .search
.next:
    add ecx, r11d
    cmp ecx, r8d
    jb .col
    mov rsi, rdx
    inc edi
    cmp edi, r9d
    jb .row

.search:
    cmp r10d, 32
    jb .exit
    mov r11d, -MAX_K
    xor r14d, r14d
.angle:
    mov edi, freq
    mov ecx, BINS
    xor eax, eax
    rep stosd
    xor ecx, ecx
    xor r13d, r13d

    ; Проекция y - k*x/512. Сдвиг 320 покрывает крайние наклоны
.project:
    mov eax, [points + rcx*8]
    imul eax, r11d
    add eax, 256
    sar eax, 9
    mov edx, [points + rcx*8 + 4]
    sub edx, eax
    add edx, 320
    ; Считаем число пар точек на одной строке
    add r13d, [freq + rdx*4]
    inc dword [freq + rdx*4]
    inc ecx
    cmp ecx, r10d
    jb .project

    test r11d, r11d
    jnz .compare
    mov [zero_score], r13d
.compare:
    cmp r13d, r14d
    jbe .next_angle
    mov r14d, r13d
    mov [best], r11d
.next_angle:
    inc r11d
    cmp r11d, MAX_K
    jle .angle

    ; Для слабого выигрыша оставляем исходный кадр
    mov eax, [zero_score]
    mov edx, eax
    shr edx, 3
    add eax, edx
    cmp r14d, eax
    jbe .exit
    cmp r14d, r10d
    jb .exit
    mov eax, [best]
    mov [r12], eax
.exit:
    pop r14
    pop r13
    pop r12
.done:
    ret
