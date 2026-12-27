format elf64
public find_bounds
public corner_level

MAX_SIDE = 1600
MIN_DIFF = 18

section '.bss' writable
    counts rd MAX_SIDE
    corners rb 4

section '.text' executable
; rdi — x0, y0, x1, y1, rsi — Gray8, edx — ширина, ecx — высота
find_bounds:
    mov r8d, edx
    mov r9d, ecx
    mov r10, rdi
    xor eax, eax
    mov edi, counts
    mov ecx, edx
    rep stosd

    call corner_level
    mov [r10], r8d
    mov [r10 + 4], r9d
    mov qword [r10 + 8], 0
    xor edi, edi
.row:
    xor ecx, ecx
    xor edx, edx
.pixel:
    movzx eax, byte [rsi]
    sub eax, r11d
    add eax, MIN_DIFF - 1
    cmp eax, 2 * MIN_DIFF - 2
    jbe .skip
    inc dword [counts + rcx*4]
    inc edx
.skip:
    inc rsi
    inc ecx
    cmp ecx, r8d
    jb .pixel

    ; Не учитываем одиночные точки и полосы короче 2% стороны
    inc edi
    cmp edx, 2
    jb .next_row
    imul edx, edx, 50
    cmp edx, r8d
    jb .next_row
    lea eax, [rdi - 1]
    cmp eax, [r10 + 4]
    jae .bottom
    mov [r10 + 4], eax
.bottom:
    mov [r10 + 12], edi
.next_row:
    cmp edi, r9d
    jb .row

    xor ecx, ecx
.col:
    mov edx, [counts + rcx*4]
    cmp edx, 2
    jb .next_col
    imul edx, edx, 50
    cmp edx, r9d
    jb .next_col
    cmp ecx, [r10]
    jae .right
    mov [r10], ecx
.right:
    lea eax, [rcx + 1]
    mov [r10 + 8], eax
.next_col:
    inc ecx
    cmp ecx, r8d
    jb .col
    ret

; rsi — Gray8, r8d и r9d — размеры, r11d — яркость фона
corner_level:
    ; Берём среднее двух центральных значений яркости углов
    mov eax, r9d
    dec eax
    imul eax, r8d
    mov dl, [rsi]
    mov [corners], dl
    mov dl, [rsi + r8 - 1]
    mov [corners + 1], dl
    lea rdx, [rsi + rax]
    mov al, [rdx]
    mov [corners + 2], al
    mov al, [rdx + r8 - 1]
    mov [corners + 3], al
    mov ecx, 3
.sort:
    xor edx, edx
.pair:
    mov ax, word [corners + rdx]
    cmp al, ah
    jbe .next
    xchg al, ah
    mov word [corners + rdx], ax
.next:
    inc edx
    cmp edx, ecx
    jb .pair
    loop .sort
    movzx r11d, byte [corners + 1]
    movzx eax, byte [corners + 2]
    add r11d, eax
    shr r11d, 1
    ret
