; Передаём один запрос из stdin в локальный TCP и ответ в stdout
BUF_SIZE = 65536
section '.bss' writable
    input_fd rd 1
    input_events rw 1
    input_ready rw 1
    tcp_fd rd 1
    tcp_events rw 1
    tcp_ready rw 1
    buf rb BUF_SIZE

section '.text' executable
relay:
    mov eax, 37             ; Прерываем и зависшую запись в stdout
    mov edi, 120
    syscall
    mov eax, 41
    mov edi, 2
    mov esi, 1
    xor edx, edx
    syscall
    test eax, eax
    js .error
    mov [tcp_fd], eax
    mov edi, eax
    mov eax, 42             ; connect
    mov esi, address
    mov edx, 16
    syscall
    test eax, eax
    js .error
    mov word [input_events], 1
    mov word [tcp_events], 1
.wait:
    mov eax, 7
    mov edi, input_fd
    mov esi, 2
    mov edx, 60000
    syscall
    cmp eax, -4
    je .wait
    test eax, eax
    jle .error
    xor edi, edi
    mov r12d, [tcp_fd]
    cmp word [tcp_ready], 0
    je .read
    mov edi, r12d
    mov r12d, 1
.read:
    xor eax, eax
    mov esi, buf
    mov edx, BUF_SIZE
    syscall
    cmp rax, -4
    je .read
    test rax, rax
    js .error
    jz .done
    mov rdx, rax
    mov edi, r12d
.write:
    mov eax, 1
    syscall
    cmp rax, -4
    je .write
    test rax, rax
    jle .error
    add rsi, rax
    sub rdx, rax
    jnz .write
    jmp .wait
.error:
    mov edi, 1
    jmp .exit
.done:
    xor edi, edi
.exit:
    mov eax, 60
    syscall
