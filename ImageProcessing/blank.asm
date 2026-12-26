format elf64
public is_blank

section '.text' executable
; rsi — Gray8, ecx — число пикселей. eax = 1 для почти белого листа.
; До 0,01% тёмных точек и не более 1% пикселей темнее 235.
is_blank:
    xor r8d, r8d
    xor r9d, r9d
    mov edx, ecx
.pixel:
    mov al, [rsi]
    cmp al, 190
    adc r8d, 0
    cmp al, 235
    adc r9d, 0
    inc rsi
    dec ecx
    jnz .pixel

    xor eax, eax
    imul r8, r8, 10000
    cmp r8, rdx
    ja .done
    imul r9d, r9d, 100
    cmp r9d, edx
    setbe al
.done:
    ret
