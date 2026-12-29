format elf64
if defined PIPE_TEST
public threshold
else
public grayscale
public grayscale16
end if

section '.text' executable
; Для проверки отмены оставляем исполнителя в pause до сигнала
if defined PIPE_TEST
threshold:
else
grayscale:
grayscale16:
end if
    mov eax, 34
    syscall
    ret
