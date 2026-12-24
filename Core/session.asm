TOKEN_SIZE = 32
if defined TEST_IDLE
    IDLE_MS = 1500
else
    IDLE_MS = 120000
end if

section '.bss' writable
    token rb TOKEN_SIZE
    supplied rb TOKEN_SIZE
    stamp rq 2
    idle_end rq 1
    deadline rq 1

section '.text' executable
; rax — миллисекунды по CLOCK_MONOTONIC
now_ms:
    mov eax, 228
    mov edi, 1
    mov esi, stamp
    syscall
    test eax, eax
    js .error
    mov rax, [stamp + 8]
    xor edx, edx
    mov ecx, 1000000
    div rcx
    imul rcx, [stamp], 1000
    add rax, rcx
    ret
.error:
    mov eax, 60
    mov edi, 1
    syscall

; eax — время на весь этап, а не на каждый пакет
set_timeout:
    push rax
    call now_ms
    pop rcx
    add rax, rcx
    mov [deadline], rax
    ret

; Секрет приходит через отдельный stdin при запуске сервера
read_token:
    mov ebx, token
    mov ebp, TOKEN_SIZE
.loop:
    xor eax, eax
    xor edi, edi
    mov rsi, rbx
    mov rdx, rbp
    syscall
    cmp rax, -4
    je .loop
    test rax, rax
    jle .error
    add rbx, rax
    sub rbp, rax
    jnz .loop
    xor eax, eax
    mov ecx, TOKEN_SIZE
.check:
    or al, [token + rcx - 1]
    loop .check
    test al, al
    jz .error
    clc
    ret
.error:
    stc
    ret

; Сравниваем все 32 байта независимо от позиции несовпадения
authorize:
    mov esi, supplied
    mov edx, TOKEN_SIZE
    call receive_all
    jc .error
    xor edx, edx
    mov ecx, TOKEN_SIZE
.loop:
    mov al, [supplied + rcx - 1]
    xor al, [token + rcx - 1]
    or dl, al
    mov byte [supplied + rcx - 1], 0
    loop .loop
    test dl, dl
    jnz .error
    mov esi, auth_ok
    mov edx, 1
    jmp send_all
.error:
    stc
    ret
