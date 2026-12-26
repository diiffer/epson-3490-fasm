format elf64
public clean_paper

; Максимум яркости на расстоянии n по горизонтали и вертикали
macro sample n {
    local right_side, top_side, bottom_side, finish
    cmp r8, n
    jb right_side
    movzx eax, byte [rsi - n]
    cmp ecx, eax
    cmovb ecx, eax
right_side:
    lea rax, [r8 + n]
    cmp rax, r10
    jae top_side
    movzx eax, byte [rsi + n]
    cmp ecx, eax
    cmovb ecx, eax
top_side:
    imul rdx, r10, n
    cmp r9, rdx
    jb bottom_side
    mov rax, rsi
    sub rax, rdx
    movzx eax, byte [rax]
    cmp ecx, eax
    cmovb ecx, eax
bottom_side:
    lea rax, [r9 + rdx]
    cmp rax, r11
    jae finish
    movzx eax, byte [rsi + rdx]
    cmp ecx, eax
    cmovb ecx, eax
finish:
}

section '.text' executable
; rdi — выход, rsi — Gray8, rdx — начало полосы, rcx — длина
; r8 — ширина, r9 — число пикселей всего снимка
clean_paper:
    push rbx
    mov rbx, rcx
    mov r10, r8
    mov r11, r9
    mov r9, rdx
    add rsi, rdx
    add rdi, rdx
    xor r8d, r8d
paper_pixel:
    movzx ecx, byte [rsi]
    sample 3
    sample 8
    sample 16

    ; Нормируем по местной белой точке. Не выбеливаем сплошную тёмную заливку
    sub ecx, 12
    mov eax, 144
    cmp ecx, eax
    cmovl ecx, eax
    movzx eax, byte [rsi]
    cmp eax, ecx
    jae .white
    imul eax, eax, 255
    xor edx, edx
    div ecx
    jmp .store
.white:
    mov al, 255
.store:
    mov [rdi], al
    inc rsi
    inc rdi
    inc r9
    inc r8
    cmp r8, r10
    jb .next
    xor r8d, r8d
.next:
    dec rbx
    jnz paper_pixel
    pop rbx
    ret
