format elf64
public _start
extrn find_slope
extrn clean_paper
extrn find_bounds
extrn grayscale
extrn threshold
SERVER = 1
include 'workers.asm'
include 'protocol.asm'

section '.data' writable
    address dw 2, 0A20Dh    ; AF_INET, порт 3490 в сетевом порядке
    host db 127, 0, 0, 1
    dq 0
    reuse dd 1
    ready db 'Listening on port 3490', 10
    ready_len = $ - ready
    error_msg db 'Cannot start or run scan server', 10
    error_len = $ - error_msg

section '.bss' writable
    listener rd 1
    client rd 1             ; struct pollfd
    events rw 1
    returned rw 1
    shutdown_flag rb 1

section '.text' executable
_start:
    cmp qword [rsp], 1
    je .start
    cmp qword [rsp], 2
    jne .error
    mov rsi, [rsp + 16]
    cmp dword [rsi], '--do'
    jne .error
    cmp dword [rsi + 4], 'cker'
    jne .error
    cmp byte [rsi + 8], 0
    jne .error
    mov dword [host], 0
.start:
    call setup_signals
    jc .error
    mov eax, 41             ; socket
    mov edi, 2
    mov esi, 1
    xor edx, edx
    syscall
    test eax, eax
    js .error
    mov [listener], eax

    mov edi, eax
    mov eax, 54             ; SO_REUSEADDR
    mov esi, 1
    mov edx, 2
    mov r10d, reuse
    mov r8d, 4
    syscall
    test eax, eax
    js .error
    mov eax, 49             ; bind
    mov esi, address
    mov edx, 16
    syscall
    test eax, eax
    js .error
    mov eax, 50             ; listen
    mov esi, 4
    syscall
    test eax, eax
    js .error
    mov eax, 1
    mov edi, 1
    mov esi, ready
    mov edx, ready_len
    syscall

.accept:
    cmp byte [shutdown_flag], 0
    jne .exit
    mov eax, 43
    mov edi, [listener]
    xor esi, esi
    xor edx, edx
    syscall
    cmp eax, -4
    je .accept
    cmp eax, -103           ; ECONNABORTED
    je .accept
    test eax, eax
    js .error
    mov [client], eax
    mov byte [cancelled], 0
    call handle_request
    mov eax, 3
    mov edi, [client]
    syscall
    jmp .accept

.error:
    mov eax, 1
    mov edi, 2
    mov esi, error_msg
    mov edx, error_len
    syscall
    mov edi, 1
    jmp .quit
.exit:
    xor edi, edi
.quit:
    mov eax, 60
    syscall
