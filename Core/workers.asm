extrn median3
MAX_WORKERS = 8
MEDIAN = -2
section '.data' writable
    level dd -1
    action dq cancel, 04000000h, sig_return, 0     ; SA_RESTORER

section '.bss' writable
    pixels rq 1
    width rq 1
    height rq 1
    gray rq 1
    workers rq 1
    pids rd MAX_WORKERS
    status rd 1
    cancelled rb 1

section '.text' executable
setup_signals:
    mov edi, 2              ; SIGINT
    call .set
    jc .done
    mov edi, 15             ; SIGTERM
.set:
    mov eax, 13
    mov esi, action
    xor edx, edx
    mov r10d, 8
    syscall
    bt rax, 63
.done:
    ret

cancel:
if defined SERVER
    mov byte [shutdown_flag], 1
end if
    mov byte [cancelled], 1
    ret
sig_return:
    mov eax, 15
    syscall

run_workers:
    mov rax, [height]
    cmp rax, [workers]
    jae .start
    mov [workers], rax
.start:
if defined SERVER
    cmp byte [operation], BATCH
    jne .ready
    call queue_init
.ready:
end if
    xor r12d, r12d          ; число запущенных процессов
.fork:
    cmp byte [cancelled], 0
    jne .stop
    mov eax, 57
    syscall
    test rax, rax
    js .error
    jz .child
    mov [pids + r12*4], eax
    inc r12
    cmp r12, [workers]
    jb .fork

.wait:
    test r12, r12
    jz .done
    cmp byte [cancelled], 0
    jne .stop
    mov eax, 61
    mov rdi, -1
    mov esi, status
if defined SERVER
    mov edx, 1              ; WNOHANG
else
    xor edx, edx
end if
    xor r10d, r10d
    syscall
    cmp rax, -4
    je .wait
    test rax, rax
    js .error

if defined SERVER
    jnz .reaped
    call now_ms
    cmp rax, [deadline]
    jae .error
    ; FIN, ошибка или лишние данные отменяют задание
    mov word [events], 2001h
    mov edi, client
    mov edx, 2
    call poll_session
    cmp rax, -4
    je .wait
    test rax, rax
    jz .wait
    jmp .error
.reaped:
end if
    ; Убираем завершившийся PID из списка активных
    xor ecx, ecx
.find:
    cmp [pids + rcx*4], eax
    je .found
    inc rcx
    cmp rcx, r12
    jb .find
    jmp .error
.found:
    dec r12
    mov eax, [pids + r12*4]
    mov [pids + rcx*4], eax
    cmp dword [status], 0
    je .wait
.error:
    mov byte [cancelled], 1
.stop:
    test r12, r12
    jz .done
    dec r12
    mov edi, [pids + r12*4]
    mov esi, 9              ; SIGKILL только для своих исполнителей
    mov eax, 62
    syscall
.reap:
    mov eax, 61
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    syscall
    cmp rax, -4
    je .reap
    jmp .stop
.done:
    ret

.child:
if defined SERVER
    call clear_token
    cmp byte [operation], BATCH
    jne .single
    call batch_worker
    jmp .exit
.single:
end if
    mov rax, r12
    call .boundary
    mov rdi, rax
    lea rax, [r12 + 1]
    call .boundary
    sub rax, rdi
    mov rsi, rax
    sub rsp, 8
    call process_pixels
.exit:
    movzx edi, byte [cancelled]
    mov eax, 60
    syscall

; Номер первой строки = i * height / workers
.boundary:
    imul rax, [height]
    xor edx, edx
    div qword [workers]
    imul rax, [width]
    ret

; rdi — первый пиксель, rsi — количество пикселей
process_pixels:
if defined SERVER
    cmp byte [operation], GRAY16
    je .wide
    CHAIN = -3
    cmp dword [level], CHAIN
    je process_step
end if
    cmp dword [level], MEDIAN
    je filter_rows
    mov rdx, rsi
    lea rsi, [rdi + rdi*2]
    add rsi, [pixels]
    add rdi, [gray]
    push rdi
    push rdx
    sub rsp, 8
    call grayscale
    add rsp, 8
    pop rsi
    pop rdi
    mov edx, [level]
    cmp edx, -1
    je .done
    jmp threshold
.done:
    ret

if defined SERVER
.wide:
    mov rdx, rsi
    add rdi, rdi
    lea rsi, [rdi + rdi*2]
    add rsi, [pixels]
    add rdi, [gray]
    jmp grayscale16
end if

; Переводим свою полосу и соседние строки в отдельный буфер Gray8
filter_rows:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi            ; начало полосы в пикселях
    mov r13, rsi            ; длина полосы
    mov r14, r12
    mov r15, r13
    test r12, r12
    jz .bottom
    sub r14, [width]
    add r15, [width]
.bottom:
    mov rax, [height]
    imul rax, [width]
    sub rax, r12
    cmp rax, r13
    je .allocate
    add r15, [width]
.allocate:
    mov eax, 9
    xor edi, edi
    mov rsi, r15
    mov edx, 3
    mov r10d, 22h           ; MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    syscall
    test rax, rax
    js .error
    mov rbx, rax

    mov rdi, rbx
    lea rsi, [r14 + r14*2]
    add rsi, [pixels]
    mov rdx, r15
    call grayscale

    mov rdi, [gray]
    add rdi, r12
    mov rsi, rbx
    add rsi, r12
    sub rsi, r14
    mov rcx, r13
    rep movsb

    ; Убираем из обработки только верх и низ всего изображения
    mov rax, r15
    xor edx, edx
    div qword [width]
    cmp rax, 3
    jb .free
    lea rcx, [rax - 2]
    mov rdx, [width]
    mov rdi, [gray]
    add rdi, r14
    add rdi, rdx
    mov rsi, rbx
    call median3
.free:
    mov eax, 11
    mov rdi, rbx
    mov rsi, r15
    syscall
    jmp .done
.error:
    mov byte [cancelled], 1
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
