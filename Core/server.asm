format elf64
public _start
extrn build_histogram
extrn build_contrast
extrn build_ocr
extrn local_filter
extrn is_blank
extrn find_slope
extrn find_fold
extrn clean_paper
extrn find_bounds
extrn find_photos
extrn rgb_histogram
extrn grayscale16
extrn grayscale
extrn threshold
SERVER = 1
include 'batch.asm'
include 'workers.asm'
include 'session.asm'
include 'pipeline.asm'
include 'protocol.asm'
include 'relay.asm'

section '.data' writable
    address dw 2, 0A20Dh    ; AF_INET, порт 3490 в сетевом порядке
    host db 127, 0, 0, 1
    dq 0
    reuse dd 1
    auth_ok db 2
    ready db 'Listening on port 3490', 10
    ready_len = $ - ready
    error_msg db 'Cannot start or run scan server', 10
    error_len = $ - error_msg

section '.bss' writable
    listener rd 1
    listen_events rw 1
    listen_ready rw 1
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
    cmp dword [rsi], '--re'
    jne .error
    cmp dword [rsi + 4], 'lay'
    jne .error
    jmp relay
.start:
    mov eax, 37             ; alarm на случай неполного ключа в stdin
    mov edi, 5
    syscall
    call read_token
    jc .error
    mov eax, 37
    xor edi, edi
    syscall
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
    mov word [listen_events], 1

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

.idle:
    call now_ms
    add rax, IDLE_MS
    mov [idle_end], rax
.accept:
    cmp byte [shutdown_flag], 0
    jne .exit
    call now_ms
    mov rdx, [idle_end]
    sub rdx, rax
    jle .exit
    mov edi, listener
    call poll_session
    cmp eax, -4
    je .accept
    cmp byte [shutdown_flag], 0
    jne .exit
    test eax, eax
    js .error
    jz .exit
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
    mov eax, TIMEOUT_MS
    call set_timeout
    call authorize
    jc .reject
    call handle_request
    call .close
    jmp .idle
.reject:
    call .close
    jmp .accept
.close:
    mov eax, 3
    mov edi, [client]
    syscall
    ret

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
    push rdi
    call clear_token
    pop rdi
    mov eax, 60
    syscall
