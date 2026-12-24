format elf64
public median3

; После сравнения меньшее значение в a, большее в b
macro order_pair a, b {
    mov eax, a
    cmp a, b
    cmova a, b
    cmova b, eax
}

macro sort_three a, b, c {
    order_pair a, b
    order_pair b, c
    order_pair a, b
}

section '.text' executable
; rdi — выход, rsi — строка над первой обрабатываемой, rdx — ширина
; rcx — число внутренних строк. Рамка уже скопирована.
median3:
    test rcx, rcx
    jz .done
    cmp rdx, 3
    jb .done
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
.row:
    lea rbp, [rdx - 2]
.pixel:
    movzx r8d, byte [rsi]
    movzx r9d, byte [rsi + 1]
    movzx r10d, byte [rsi + 2]
    movzx r11d, byte [rsi + rdx]
    movzx r12d, byte [rsi + rdx + 1]
    movzx r13d, byte [rsi + rdx + 2]
    movzx r14d, byte [rsi + rdx*2]
    movzx r15d, byte [rsi + rdx*2 + 1]
    movzx ebx, byte [rsi + rdx*2 + 2]

    sort_three r8d, r9d, r10d
    sort_three r11d, r12d, r13d
    sort_three r14d, r15d, ebx

    ; Максимум первых, медиана средних и минимум последних
    cmp r8d, r11d
    cmovb r8d, r11d
    cmp r8d, r14d
    cmovb r8d, r14d
    sort_three r9d, r12d, r15d
    cmp r10d, r13d
    cmova r10d, r13d
    cmp r10d, ebx
    cmova r10d, ebx
    sort_three r8d, r12d, r10d

    mov [rdi + 1], r12b
    inc rsi
    inc rdi
    dec rbp
    jnz .pixel
    add rsi, 2
    add rdi, 2
    dec rcx
    jnz .row

    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.done:
    ret
