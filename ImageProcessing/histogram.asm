format elf64
public build_histogram
public build_contrast
public build_ocr

BINS = 256
OTSU = BINS * 4
OCR_TAIL = 200
OCR_MIN_RANGE = 16

STEP_OTSU = 14
STEP_CONTRAST = 15
STEP_SAUVOLA = 16

BEST_DELTA = 0
BEST_WEIGHT = 8
DARK_COUNT = 16
DARK_SUM = 24
LOW_PART = 32
MID_PART = 40
HIGH_PART = 48
BYTES = 56

; rdx:rax:rsi = delta² * weight. Для 128 МиБ RGB нужны до 163 бит.
macro score_product delta, weight {
    mov rax, delta
    mul rax
    mov rbx, rdx
    mul weight
    mov rsi, rax
    mov rbp, rdx
    mov rax, rbx
    mul weight
    add rax, rbp
    adc rdx, 0
}

section '.text' executable

; rdi — 256 счётчиков и порог Оцу, rsi — Gray8, rdx — число пикселей
; eax — рекомендуемый фильтр, 0 для почти однородного снимка
build_histogram:
    mov r8, rdi
    mov ecx, BINS
    xor eax, eax
    rep stosd
    mov dword [r8 + OTSU], 128
    test rdx, rdx
    jz .empty
    xor r9d, r9d            ; сумма яркостей всего кадра
    xor ecx, ecx
.count:
    movzx eax, byte [rsi + rcx]
    inc dword [r8 + rax*4]
    add r9, rax
    inc rcx
    cmp rcx, rdx
    jb .count

    push rbx
    push rbp
    push r12
    push r13
    push r14
    sub rsp, BYTES
    mov r12, rdx            ; N — число пикселей
    mov qword [rsp + BEST_DELTA], 0
    mov qword [rsp + BEST_WEIGHT], 1
    mov qword [rsp + DARK_COUNT], 0

    ; Перебираем границу между тёмным и светлым классами.
    xor ecx, ecx
    xor r10d, r10d          ; n — размер тёмного класса
    xor r11d, r11d          ; s — сумма его яркостей
    xor edi, edi            ; сумма квадратов яркостей
.split:
    mov eax, [r8 + rcx*4]
    test eax, eax
    jz .next
    add r10, rax
    imul rax, rcx
    add r11, rax
    imul rax, rcx
    add rdi, rax
    cmp r10, r12
    je .suggest

    ; Сравниваем дроби (S*n - s*N)² / (n*(N-n)) крест-накрест.
    mov r13, r9
    imul r13, r10
    mov rax, r11
    imul rax, r12
    sub r13, rax
    mov r14, r12
    sub r14, r10
    imul r14, r10
    score_product r13, qword [rsp + BEST_WEIGHT]
    mov [rsp + LOW_PART], rsi
    mov [rsp + MID_PART], rax
    mov [rsp + HIGH_PART], rdx
    score_product [rsp + BEST_DELTA], r14
    sub rsi, [rsp + LOW_PART]
    sbb rax, [rsp + MID_PART]
    sbb rdx, [rsp + HIGH_PART]
    jnc .next               ; при равенстве оставляем первый порог

    mov [rsp + BEST_DELTA], r13
    mov [rsp + BEST_WEIGHT], r14
    mov [rsp + DARK_COUNT], r10
    mov [rsp + DARK_SUM], r11
    lea eax, [rcx + 1]      ; threshold делает белыми значения >= порога
    mov [r8 + OTSU], eax
.next:
    inc ecx
    cmp ecx, BINS
    jb .split

.suggest:
    ; Не применяем автоулучшение при доле одного класса до 0,1%.
    xor eax, eax
    mov rcx, [rsp + DARK_COUNT]
    imul rsi, rcx, 1000
    cmp rsi, r12
    jbe .done
    mov r8, r12
    sub r8, rcx
    imul rsi, r8, 1000
    cmp rsi, r12
    jbe .done

    ; r11:r10 = N*сумма квадратов - S² = N²*дисперсия.
    mov rax, rdi
    mul r12
    mov r10, rax
    mov r11, rdx
    mov rax, r9
    mul rax
    sub r10, rax
    sbb r11, rdx
    imul rsi, r12, 3
    imul rsi, rsi
    xor eax, eax
    test r11, r11
    jnz .separation
    cmp r10, rsi
    jb .done

    ; Доля межклассовой дисперсии >= 90%: 10*delta² >= 9*weight*N²*дисперсия.
.separation:
    imul rsi, [rsp + BEST_WEIGHT], 9
    mov rax, r10
    mul rsi
    mov r10, rax
    imul r11, rsi
    add r11, rdx
    mov rax, [rsp + BEST_DELTA]
    imul rsi, rax, 10
    mul rsi
    sub rax, r10
    sbb rdx, r11
    mov eax, STEP_OTSU
    jae .done

    ; Мало тёмных точек на светлой бумаге — берём локальный порог.
    mov eax, STEP_CONTRAST
    imul rcx, 3
    cmp rcx, r12
    jae .done
    sub r9, [rsp + DARK_SUM]
    imul r8, 175
    cmp r9, r8
    jbe .done
    mov eax, STEP_SAUVOLA
.done:
    add rsp, BYTES
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.empty:
    ret

; rdi — таблица замены, rsi — непустая гистограмма
build_contrast:
    xor edx, edx            ; обычный контраст без отсечения и инверсии

; Для OCR edx — число пикселей. Отбрасываем по 0,5% с каждого края.
build_ocr:
    mov r11d, edx
    mov eax, edx
    xor edx, edx
    mov ecx, OCR_TAIL
    div ecx
    mov r10d, eax
    xor r8d, r8d
.low:
    sub eax, [rsi + r8*4]
    jc .high_start
    inc r8d
    jmp .low
.high_start:
    mov eax, r10d
    mov r9d, BINS - 1
.high:
    sub eax, [rsi + r9*4]
    jc .range
    dec r9d
    jmp .high
.range:
    sub r9d, r8d
    jz .identity
    test r11d, r11d
    jz .fill
    cmp r9d, OCR_MIN_RANGE
    jae .fill
.identity:
    xor r8d, r8d            ; не растягиваем шум почти однородной страницы
    mov r9d, 255
.fill:
    xor ecx, ecx
    xor r10d, r10d          ; число тёмных пикселей после коррекции
.next:
    mov eax, ecx
    sub eax, r8d
    jnc .scale
    xor eax, eax
.scale:
    cmp eax, r9d
    cmova eax, r9d
    imul eax, 255
    xor edx, edx
    div r9d
    cmp eax, 128
    jae .store
    add r10d, [rsi + rcx*4]
.store:
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, BINS
    jb .next

    test r11d, r11d
    jz .done
    add r10d, r10d
    cmp r10d, r11d
    jbe .done
.invert:
    not byte [rdi + rcx - 1]
    dec ecx
    jnz .invert
.done:
    ret
