format elf64
public find_photos
public rgb_histogram
extrn corner_level

MAX_SIDE = 1600
LIMIT = 16
STRIDE = 20
SCALE = 256
SLOPE = 72
MIN_DIFF = 14

section '.bss' writable
    points rd MAX_SIDE * MAX_SIDE
    best_area rq 1
    best rd 5

section '.text' executable

; rdi — три массива по 256 счётчиков, rsi — RGB8, edx — число точек
rgb_histogram:
    mov r8, rdi
    mov ecx, 3 * 256
    xor eax, eax
    rep stosd
.pixel:
    movzx eax, byte [rsi]
    inc dword [r8 + rax*4]
    movzx eax, byte [rsi + 1]
    inc dword [r8 + rax*4 + 1024]
    movzx eax, byte [rsi + 2]
    inc dword [r8 + rax*4 + 2048]
    add rsi, 3
    dec edx
    jnz .pixel
    ret

; Ставим точку в очередь один раз, сразу стирая её из маски.
macro visit {
    cmp byte [rsi + rax], 0
    je @f
    mov byte [rsi + rax], 0
    mov [points + r11*4], eax
    inc r11d
@@:
}

; rdi — число рамок и их координаты, rsi — Gray8, edx — ширина, ecx — высота
find_photos:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r8d, edx
    mov r9d, ecx
    call corner_level
    imul r9d, r8d
    xor ecx, ecx
.mask:
    movzx eax, byte [rsi + rcx]
    sub eax, r11d
    add eax, MIN_DIFF - 1
    cmp eax, 2 * MIN_DIFF - 2
    seta byte [rsi + rcx]
    inc ecx
    cmp ecx, r9d
    jb .mask

    mov rdx, rdi
    xor eax, eax
    mov ecx, 1 + LIMIT * 5
    rep stosd
    mov rdi, rdx
    xor r10d, r10d
.scan:
    cmp byte [rsi + r10], 0
    je .next
    xor r11d, r11d
    mov eax, r10d
    visit
    xor ebx, ebx
.pop:
    mov ecx, [points + rbx*4]
    mov eax, ecx
    xor edx, edx
    div r8d
    ; Вместо обработанного индекса сохраняем y:x для подбора угла.
    mov word [points + rbx*4], dx
    mov word [points + rbx*4 + 2], ax
    test edx, edx
    jz .right
    lea eax, [rcx - 1]
    visit
.right:
    inc edx
    cmp edx, r8d
    jae .up
    lea eax, [rcx + 1]
    visit
.up:
    mov eax, ecx
    sub eax, r8d
    jc .down
    visit
.down:
    lea eax, [rcx + r8]
    cmp eax, r9d
    jae .advance
    visit
.advance:
    inc ebx
    cmp ebx, r11d
    jb .pop
    cmp r11d, 144
    jb .next
    imul eax, r11d, 160
    cmp eax, r9d
    jb .next

    call .measure
    cmp dword [rdi], LIMIT
    je .done
.next:
    inc r10d
    cmp r10d, r9d
    jb .scan
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; Ищем минимальный прямоугольник в осях u = 256x + ky, v = 256y - kx.
; Учитываем длину осей при сравнении площадей, деление не требуется.
.measure:
    mov qword [best_area], -1
    mov ebx, -SLOPE
.angle:
    mov r12d, 7FFFFFFFh
    mov r13d, 80000000h
    mov r14d, r12d
    mov r15d, r13d
    xor ecx, ecx
.project:
    movzx eax, word [points + rcx*4]
    movzx edx, word [points + rcx*4 + 2]
    shl eax, 8
    imul edx, ebx
    add eax, edx
    cmp eax, r12d
    cmovl r12d, eax
    cmp eax, r13d
    cmovg r13d, eax
    movzx edx, word [points + rcx*4]
    movzx eax, word [points + rcx*4 + 2]
    imul edx, ebx
    shl eax, 8
    sub eax, edx
    cmp eax, r14d
    cmovl r14d, eax
    cmp eax, r15d
    cmovg r15d, eax
    inc ecx
    cmp ecx, r11d
    jb .project

    mov eax, r13d
    sub eax, r12d
    mov edx, r15d
    sub edx, r14d
    add eax, SCALE
    add edx, SCALE
    imul rax, rdx
    cmp qword [best_area], -1
    je .better
    mov ecx, [best + 16]
    imul ecx, ecx
    add ecx, SCALE * SCALE
    imul rcx, rax
    mov edx, ebx
    imul edx, edx
    add edx, SCALE * SCALE
    imul rdx, [best_area]
    cmp rcx, rdx
    jae .step
.better:
    mov [best_area], rax
    mov [best], r12d
    mov [best + 4], r13d
    mov [best + 8], r14d
    mov [best + 12], r15d
    mov [best + 16], ebx
.step:
    add ebx, 2
    cmp ebx, SLOPE
    jle .angle

    ; Отсеиваем тонкие полосы и разреженный мусор.
    mov eax, [best + 4]
    sub eax, [best]
    cmp eax, 10 * SCALE
    jl .return
    mov eax, [best + 12]
    sub eax, [best + 8]
    cmp eax, 10 * SCALE
    jl .return
    imul rax, r11, 4 * SCALE * SCALE
    cmp rax, [best_area]
    jb .return
    imul edx, [rdi], STRIDE
    xor ecx, ecx
.copy:
    mov eax, [best + rcx]
    mov [rdi + rdx + 4], eax
    add edx, 4
    add ecx, 4
    cmp ecx, STRIDE
    jb .copy
    inc dword [rdi]
.return:
    ret
