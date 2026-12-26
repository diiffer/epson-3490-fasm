format elf64
public threshold

section '.text' executable
; rdi — буфер, rsi — число пикселей, dl — порог
threshold:
    test rsi, rsi
    jz .done
.loop:
    cmp byte [rdi], dl
    setae al
    neg al
    mov [rdi], al
    inc rdi
    dec rsi
    jnz .loop
.done:
    ret
