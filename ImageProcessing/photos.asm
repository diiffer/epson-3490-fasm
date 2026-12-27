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
MAX_DRIFT = 48
EDGE_PART = 24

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

; Область целиком в узкой полосе у одной из кромок стекла.
macro check_edge lo, hi, side {
    imul eax, side, SCALE
    imul edx, hi, EDGE_PART
    cmp edx, eax
    jb .return
    sub eax, lo
    imul eax, EDGE_PART
    imul edx, side, SCALE
    cmp eax, edx
    jb .return
}

; rdi — число рамок и их координаты, rsi — Gray8, edx — ширина, ecx — высота
find_photos:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r8d, edx
    mov r9d, ecx
    mov rdx, rdi
    xor eax, eax
    mov ecx, 1 + LIMIT * 5
    rep stosd
    mov rdi, rdx
    cmp r9d, 4
    jb .done
    push rdi
    call corner_level
    call .mask
    pop rdi
    mov ebp, r9d
    imul r9d, r8d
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
    pop rbp
    ret

; rsi — Gray8, r8d и r9d — размеры, r11d — запасной уровень фона.
; В каждом столбце берём две полосы с отступом от кромки стекла.
.mask:
    mov ebx, r9d
    shr ebx, 7
    jnz .start
    inc ebx
.start:
    imul r11d, ebx
    mov r10d, r9d
    dec r10d
    imul r10d, r8d
    xor ecx, ecx
.column:
    mov eax, ebx
    imul eax, r8d
    lea rdx, [rsi + rcx]
    lea r12, [rdx + rax]
    add rdx, r10
    sub rdx, rax
    xor r13d, r13d
    xor r14d, r14d
    mov r15d, ebx
.sample:
    movzx eax, byte [r12]
    add r13d, eax
    movzx eax, byte [rdx]
    add r14d, eax
    add r12, r8
    sub rdx, r8
    dec r15d
    jnz .sample

    ; Если одна полоса попала на снимок, берём фон последнего надёжного столбца.
    sub r14d, r13d
    imul eax, ebx, MAX_DRIFT
    cmp r14d, eax
    jg .fallback
    neg eax
    cmp r14d, eax
    jl .fallback
    lea r11d, [r14 + r13*2]
    shr r11d, 1
    jmp .line
.fallback:
    mov r13d, r11d
    xor r14d, r14d
.line:
    ; Линейно меняем фон от верхней полосы к нижней.
    ; Умножаем порог и яркость на общий знаменатель, чтобы обойтись без деления.
    lea edx, [r9 - 1]
    imul r13d, edx
    imul edx, ebx
    imul r12d, edx, MIN_DIFF
    sub r13d, r12d
    inc r13d
    lea r15d, [r12 + r12 - 2]
    lea rax, [rsi + rcx]
    mov edi, r9d
.row:
    movzx r12d, byte [rax]
    imul r12d, edx
    sub r12d, r13d
    cmp r12d, r15d
    seta byte [rax]
    add r13d, r14d
    add rax, r8
    dec edi
    jnz .row
    inc ecx
    cmp ecx, r8d
    jb .column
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

    ; При k = 0 проекции совпадают с осями кадра.
    test ebx, ebx
    jnz .area
    check_edge r12d, r13d, r8d
    check_edge r14d, r15d, ebp
.area:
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
