format elf64
public _start

section '.data' writable
    msg db 'FASM x86-64 OK', 10
    msg_len = $ - msg

section '.text' executable
_start:
    mov eax, 1
    mov edi, 1
    mov rsi, msg
    mov edx, msg_len
    syscall

    xor edi, edi
    cmp rax, msg_len
    setne dil
    mov eax, 60
    syscall
