format elf64
public local_filter

SAUVOLA = 16
SHARP = 17
SOBEL = 19
MINIMUM = 20
INVERT = 22
DUST = 24
BLEED = 25
DARK = 96
PAPER = 220
LIGHT = 185
WHITE = 240
SPREAD = 12

RADIUS = 7
WINDOW = RADIUS * 2 + 1
ROW = WINDOW * 8
FINISH = ROW + 8
BYTES = FINISH + 8

section '.rodata'
    k dq 0.2
    one dq 1.0
    scale dq 128.0

; Выбрать минимум или максимум в окне 3×3
macro extreme op {
    cmp eax, ebx
    op eax, ebx
    cmp eax, ebp
    op eax, ebp
    cmp eax, r12d
    op eax, r12d
    cmp eax, r13d
    op eax, r13d
    cmp eax, r14d
    op eax, r14d
    cmp eax, r15d
    op eax, r15d
    cmp eax, edx
    op eax, edx
    cmp eax, ecx
    op eax, ecx
}

section '.text' executable
; rdi — выход, rsi — Gray8, rdx — начало полосы, rcx — длина
; r8 — ширина, r9 — число пикселей снимка, eax — код фильтра
local_filter:
    test rcx, rcx
    jz .done
    cmp eax, SAUVOLA
    je sauvola
    add rdi, rdx
    add rsi, rdx
    cmp eax, INVERT
    je .invert

    ; Рамка остаётся исходной только по краям снимка, не на стыках полос
    mov r10d, eax
    lea r11, [rsi + rcx]
    lea rax, [rdx + rcx]
    push rdi
    push rsi
    rep movsb
    pop rsi
    pop rdi
    cmp r8, 3
    jb .done
    cmp rax, r9
    jne .top
    sub r11, r8
.top:
    test rdx, rdx
    jnz .start
    add rdi, r8
    add rsi, r8
.start:
    cmp rsi, r11
    jae .done
    sub rsi, r8
    sub r11, r8
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
.row:
    inc rsi
    inc rdi
    lea r9, [rsi + r8 - 2]
.pixel:
    movzx ebx, byte [rsi - 1]
    movzx ebp, byte [rsi]
    movzx r12d, byte [rsi + 1]
    movzx r13d, byte [rsi + r8 - 1]
    movzx eax, byte [rsi + r8]
    movzx r14d, byte [rsi + r8 + 1]
    movzx r15d, byte [rsi + r8*2 - 1]
    movzx edx, byte [rsi + r8*2]
    movzx ecx, byte [rsi + r8*2 + 1]
    cmp r10d, DUST
    je .dust
    cmp r10d, BLEED
    je .bleed
    cmp r10d, SOBEL
    je .sobel
    cmp r10d, MINIMUM
    je .min
    ja .max

    add ebp, edx
    add r13d, r14d
    add ebp, r13d
    cmp r10d, SHARP
    je .sharp
    ; Гаусс, веса строк и столбцов 1, 2, 1
    add ebx, r12d
    add ecx, r15d
    add ebx, ecx
    lea eax, [ebp + eax*2]
    lea eax, [ebx + eax*2]
    shr eax, 4
    jmp .store
; Только одиночная точка на светлой бумаге
.dust:
    cmp eax, DARK
    ja .store
    mov eax, 255
    extreme cmova
    cmp eax, PAPER
    jae .store
    mov al, [rsi + r8]
    jmp .store

; Осветляем ровную тень, не трогаем перепады яркости
.bleed:
    cmp eax, LIGHT
    jb .store
    cmp eax, WHITE
    jae .store
    extreme cmova
    push rax
    movzx eax, byte [rsi + r8]
    extreme cmovb
    pop rdx
    sub eax, edx
    cmp eax, SPREAD
    movzx eax, byte [rsi + r8]
    ja .store
    mov edx, 255
    sub edx, eax
    shr edx, 2
    add eax, edx
    jmp .store
.sharp:
    lea eax, [eax + eax*4]
    sub eax, ebp
    xor ecx, ecx
    test eax, eax
    cmovs eax, ecx
    jmp .limit
.sobel:
    ; Вклад диагоналей общий для обеих производных
    sub ecx, ebx
    sub r12d, r15d
    sub r14d, r13d
    sub edx, ebp
    lea eax, [ecx + r14d*2]
    lea edx, [ecx + edx*2]
    add eax, r12d
    sub edx, r12d
    mov ecx, eax
    neg ecx
    cmovns eax, ecx
    mov ecx, edx
    neg ecx
    cmovns edx, ecx
    add eax, edx
.limit:
    mov ecx, 255
    cmp eax, ecx
    cmova eax, ecx
    jmp .store
.min:
    extreme cmova
    jmp .store
.max:
    extreme cmovb
.store:
    mov [rdi], al
    inc rdi
    inc rsi
    cmp rsi, r9
    jb .pixel
    inc rsi
    inc rdi
    cmp rsi, r11
    jb .row
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.done:
    ret
.invert:
    mov al, [rsi]
    not al
    mov [rdi], al
    inc rsi
    inc rdi
    dec rcx
    jnz .invert
    ret

; Кольцо из 15 пар (сумма, сумма квадратов) по столбцам окна
sauvola:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, BYTES
    mov [rsp + ROW], rdx
    add rcx, rdx
    mov [rsp + FINISH], rcx
.row:
    ; r12 — начало верхней строки окна, r13 — число строк
    mov rcx, [rsp + ROW]
    imul rax, r8, RADIUS
    xor edx, edx
    mov r12, rcx
    sub r12, rax
    cmovb r12, rdx
    add rax, rcx
    add rax, r8
    cmp rax, r9
    cmova rax, r9
    sub rax, r12
    div r8
    mov r13, rax
    cvtsi2sd xmm5, r13d
    xorpd xmm4, xmm4       ; число точек в окне
    xor r14d, r14d
    xor r15d, r15d
    xor r10d, r10d
    xor r11d, r11d
.column:
    cmp r10, WINDOW
    jb .right
    sub r14d, [rsp + r11]
    sub r15d, [rsp + r11 + 4]
    subsd xmm4, xmm5
.right:
    cmp r10, r8
    jae .center
    lea rax, [rsi + r12]
    add rax, r10
    mov ecx, r13d
    xor ebx, ebx
    xor ebp, ebp
.sum:
    movzx edx, byte [rax]
    add ebx, edx
    imul edx, edx
    add ebp, edx
    add rax, r8
    dec ecx
    jnz .sum
    mov [rsp + r11], ebx
    mov [rsp + r11 + 4], ebp
    add r14d, ebx
    add r15d, ebp
    addsd xmm4, xmm5
.center:
    cmp r10, RADIUS
    jb .next
    ; Порог = m * (1 + k * (s / 128 - 1)), s² = E(x²) - m²
    cvtsi2sd xmm0, r14d
    cvtsi2sd xmm1, r15d
    divsd xmm0, xmm4
    divsd xmm1, xmm4
    movapd xmm2, xmm0
    mulsd xmm2, xmm0
    subsd xmm1, xmm2
    sqrtsd xmm1, xmm1
    divsd xmm1, [scale]
    subsd xmm1, [one]
    mulsd xmm1, [k]
    addsd xmm1, [one]
    mulsd xmm1, xmm0
    mov rax, [rsp + ROW]
    lea rax, [rax + r10 - RADIUS]
    movzx edx, byte [rsi + rax]
    cvtsi2sd xmm2, edx
    comisd xmm2, xmm1
    setae dl
    neg dl
    mov [rdi + rax], dl
.next:
    add r11d, 8
    cmp r11d, WINDOW * 8
    jb .advance
    xor r11d, r11d
.advance:
    inc r10
    lea rax, [r8 + RADIUS]
    cmp r10, rax
    jb .column
    add [rsp + ROW], r8
    mov rax, [rsp + ROW]
    cmp rax, [rsp + FINISH]
    jb .row
    add rsp, BYTES
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
