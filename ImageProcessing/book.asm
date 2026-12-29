format elf64
public find_fold

MIN_SIDE = 32
MIN_SHADOW = 24
FLAT = 6

section '.bss' writable
    shade rd 1600
    bins rd 256

section '.text' executable
; rdi — ответ, rsi — Gray8, edx — ширина, ecx — высота
; Ищем самую тёмную полосу в средней трети разворота
find_fold:
    mov qword [rdi + 8], 0
    mov qword [rdi], 0
    mov eax, edx
    shr eax, 1
    mov [rdi], eax
    cmp edx, MIN_SIDE
    jb .done
    cmp ecx, MIN_SIDE
    jb .done
    push rbx
    push rbp
    push r12
    push r13
    mov r8d, edx
    mov r9d, ecx
    mov eax, edx
    xor edx, edx
    mov ecx, 3
    div ecx
    mov ebp, eax
    mov r10d, r8d
    sub r10d, eax
    mov ebx, eax
    xor r11d, r11d
    xor r12d, r12d
    mov r13d, eax
.column:
    push rdi
    mov edi, bins
    mov ecx, 256
    xor eax, eax
    rep stosd
    pop rdi
    mov ecx, r9d
    lea rdx, [rsi + rbx]
.row:
    movzx eax, byte [rdx]
    inc dword [bins + rax*4]
    add rdx, r8
    dec ecx
    jnz .row

    ; Верхняя четверть яркости отделяет фон бумаги от букв у сгиба
    lea ecx, [r9d + 3]
    shr ecx, 2
    mov eax, 255
.bin:
    sub ecx, [bins + rax*4]
    jbe .found
    dec eax
    jmp .bin
.found:
    xor eax, 255
    mov [shade + rbx*4], eax
    add r11d, eax
    cmp eax, r12d
    cmova r12d, eax
    cmova r13d, ebx
    inc ebx
    cmp ebx, r10d
    jb .column
    mov eax, r11d
    mov ecx, r10d
    sub ecx, ebp
    xor edx, edx
    div ecx
    mov edx, r12d
    sub edx, eax
    mov [rdi + 4], edx
    cmp edx, MIN_SHADOW
    jb .end

    ; Середина плоской тени, если несколько столбцов почти равны
    mov ebx, r13d
    sub r12d, FLAT
.left:
    cmp r13d, ebp
    jbe .right
    cmp [shade + r13*4 - 4], r12d
    jb .right
    dec r13d
    jmp .left
.right:
    inc ebx
    cmp ebx, r10d
    jae .middle
    cmp [shade + rbx*4], r12d
    jae .right
.middle:
    add ebx, r13d
    shr ebx, 1
    mov [rdi], ebx
.end:
    pop r13
    pop r12
    pop rbp
    pop rbx
.done:
    ret
