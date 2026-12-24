format elf64
public grayscale

section '.text' executable
; Для проверки отмены оставляем исполнителя в pause до сигнала
grayscale:
    mov eax, 34
    syscall
    ret
