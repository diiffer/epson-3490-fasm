format elf64
public grayscale

section '.text' executable
; rdi — результат, rsi — RGB, rdx — число пикселей
grayscale:
    test rdx, rdx
    jz .done
.loop:
    movzx eax, byte [rsi]
    imul eax, eax, 77
    movzx ecx, byte [rsi + 1]
    imul ecx, ecx, 150
    add eax, ecx
    movzx ecx, byte [rsi + 2]
    imul ecx, ecx, 29
    add eax, ecx
    shr eax, 8
    mov [rdi], al
    add rsi, 3
    inc rdi
    dec rdx
    jnz .loop
.done:
    ret
