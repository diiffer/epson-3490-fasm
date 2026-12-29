format elf64
public epson_phase
public epson_firmware

STATUS_SIZE = 8
STATUS_MASK = 3Eh
INQUIRY_SIZE = 120
HWST = 40

section '.text' executable

; rdi — блок статуса, rsi — длина, dl — ожидаемая фаза обмена
epson_phase:
    xor eax, eax
    cmp rsi, STATUS_SIZE
    jne .done
    cmp [rdi], dl
    jne .done
    test byte [rdi + 1], STATUS_MASK
    setz al
.done:
    ret

; Первый INQUIRY. -1 — неполный ответ, 1 — прошивка загружена
epson_firmware:
    mov eax, -1
    cmp rsi, INQUIRY_SIZE
    jne .done
    xor eax, eax
    test byte [rdi + HWST], 2
    setz al
.done:
    ret
