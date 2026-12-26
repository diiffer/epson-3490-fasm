format elf64
public build_histogram
public build_contrast

BINS = 256
OTSU = BINS * 4

STEP_OTSU = 14
STEP_CONTRAST = 15
STEP_SAUVOLA = 16

section '.rodata'
    separation dq 0.9

section '.text' executable

; rdi — 256 счётчиков и порог Оцу, rsi — Gray8, rdx — число пикселей
; eax — рекомендуемый фильтр, 0 для почти однородного снимка
build_histogram:
    mov r8, rdi
    mov ecx, BINS
    xor eax, eax
    rep stosd
    mov dword [r8 + OTSU], 128
    xor r9d, r9d            ; сумма яркостей всего кадра
    xor ecx, ecx
.count:
    movzx eax, byte [rsi + rcx]
    inc dword [r8 + rax*4]
    add r9, rax
    inc rcx
    cmp rcx, rdx
    jb .count

    ; Перебираем границу между тёмным и светлым классами.
    xor ecx, ecx
    xor r10d, r10d          ; n — размер тёмного класса
    xor r11d, r11d          ; s — сумма его яркостей
    xor edi, edi            ; сумма квадратов яркостей
    xorpd xmm2, xmm2
    xorps xmm3, xmm3
.split:
    mov eax, [r8 + rcx*4]
    test eax, eax
    jz .next
    add r10, rax
    imul rax, rcx
    add r11, rax
    imul rax, rcx
    add rdi, rax
    cmp r10, rdx
    je .suggest

    ; Максимизируем (S*n - s*N)^2 / (n*(N-n)). Квадрат не помещается в int64.
    mov rax, r9
    imul rax, r10
    mov rsi, r11
    imul rsi, rdx
    sub rax, rsi
    cvtsi2sd xmm0, rax
    mulsd xmm0, xmm0
    mov rax, rdx
    sub rax, r10
    imul rax, r10
    cvtsi2sd xmm1, rax
    divsd xmm0, xmm1
    comisd xmm0, xmm2
    jbe .next
    movsd xmm2, xmm0
    movq xmm3, r10          ; число тёмных пикселей при лучшем разбиении
    movq xmm4, r11          ; сумма их яркостей
    lea eax, [rcx + 1]      ; threshold делает белыми значения >= порога
    mov [r8 + OTSU], eax
.next:
    inc ecx
    cmp ecx, BINS
    jb .split

.suggest:
    ; Не применяем автоулучшение при доле одного класса до 0,1%.
    xor eax, eax
    movq rcx, xmm3
    imul rsi, rcx, 1000
    cmp rsi, rdx
    jbe .done
    mov r8, rdx
    sub r8, rcx
    imul rsi, r8, 1000
    cmp rsi, rdx
    jbe .done

    ; Дисперсия, умноженная на N², должна быть не меньше 9*N².
    cvtsi2sd xmm0, rdi
    cvtsi2sd xmm1, rdx
    mulsd xmm0, xmm1
    cvtsi2sd xmm5, r9
    mulsd xmm5, xmm5
    subsd xmm0, xmm5
    imul rsi, rdx, 3
    cvtsi2sd xmm1, rsi
    mulsd xmm1, xmm1
    comisd xmm0, xmm1
    jb .done

    ; Если разбиение объясняет 90% разброса, достаточно одного порога.
    mov eax, STEP_OTSU
    mulsd xmm0, [separation]
    comisd xmm2, xmm0
    jae .done

    ; Мало тёмных точек на светлой бумаге — берём локальный порог.
    mov eax, STEP_CONTRAST
    imul rcx, 3
    cmp rcx, rdx
    jae .done
    movq rsi, xmm4
    sub r9, rsi
    imul r8, 175
    cmp r9, r8
    jbe .done
    mov eax, STEP_SAUVOLA
.done:
    ret

; rdi — таблица замены, rsi — непустая гистограмма
build_contrast:
    xor r8d, r8d
.low:
    cmp dword [rsi + r8*4], 0
    jne .high_start
    inc r8d
    jmp .low
.high_start:
    mov r9d, BINS - 1
.high:
    cmp dword [rsi + r9*4], 0
    jne .range
    dec r9d
    jmp .high
.range:
    sub r9d, r8d
    jnz .fill
    xor r8d, r8d            ; однородный кадр оставляем без изменений
    mov r9d, 255
.fill:
    xor ecx, ecx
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
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, BINS
    jb .next
    ret
