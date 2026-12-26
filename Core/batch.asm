BATCH = 7
PAGE_INFO = 12

; Очередь полос в конце общей области mmap
CAPACITY = 64
Q_LOCK = 0
Q_HEAD = 4
Q_COUNT = 8
Q_NEXT = 12
Q_END = 16
Q_CHUNK = 20
Q_ITEMS = 24
START = 0
LENGTH = 4
SLOT = 8
Q_BYTES = Q_ITEMS + CAPACITY * SLOT

section '.bss' writable
    queue_ptr rq 1

section '.text' executable
; Родитель заново заполняет очередь перед каждым проходом
queue_init:
    mov r8, [queue_ptr]
    mov dword [r8 + Q_LOCK], 0
    mov dword [r8 + Q_HEAD], 0
    mov dword [r8 + Q_COUNT], 0
    mov dword [r8 + Q_NEXT], 0
    mov eax, dword [height]
    imul eax, dword [width]
    mov [r8 + Q_END], eax

    ; До 32 строк за раз, для низких изображений полосы меньше
    mov eax, dword [height]
    xor edx, edx
    div dword [workers]
    mov ecx, 32
    cmp eax, ecx
    cmova eax, ecx
    imul eax, dword [width]
    mov [r8 + Q_CHUNK], eax
.fill:
    call queue_push
    jc .done
    cmp dword [r8 + Q_COUNT], CAPACITY
    jb .fill
.done:
    ret

; r8 — очередь, CF = 1, если все строки уже распределены
queue_push:
    mov eax, [r8 + Q_NEXT]
    mov edx, [r8 + Q_END]
    sub edx, eax
    jz .empty
    cmp edx, [r8 + Q_CHUNK]
    cmova edx, [r8 + Q_CHUNK]
    mov ecx, [r8 + Q_HEAD]
    add ecx, [r8 + Q_COUNT]
    and ecx, CAPACITY - 1
    mov [r8 + Q_ITEMS + rcx*SLOT + START], eax
    mov [r8 + Q_ITEMS + rcx*SLOT + LENGTH], edx
    add [r8 + Q_NEXT], edx
    inc dword [r8 + Q_COUNT]
    clc
    ret
.empty:
    stc
    ret

; Состояния блокировки: 0 — свободно, 1 — занято, 2 — есть ожидающие
queue_lock:
    mov rdi, [queue_ptr]
    xor eax, eax
    mov edx, 1
    lock cmpxchg [rdi + Q_LOCK], edx
    je .done
.retry:
    mov eax, 2
    xchg [rdi + Q_LOCK], eax
    test eax, eax
    jz .done
    mov eax, 202            ; futex, FUTEX_WAIT
    xor esi, esi
    mov edx, 2
    xor r10d, r10d
    syscall
    jmp .retry
.done:
    ret

queue_unlock:
    xor eax, eax
    xchg [rdi + Q_LOCK], eax
    cmp eax, 2
    jne .done
    mov eax, 202            ; FUTEX_WAKE
    mov esi, 1
    mov edx, 1
    syscall
.done:
    ret

; Один исполнитель обрабатывает несколько полос до опустошения очереди
batch_worker:
.next:
    call queue_lock
    mov r8, rdi
    cmp dword [r8 + Q_COUNT], 0
    je queue_unlock
    mov ecx, [r8 + Q_HEAD]
    mov r12d, [r8 + Q_ITEMS + rcx*SLOT + START]
    mov ebx, [r8 + Q_ITEMS + rcx*SLOT + LENGTH]
    inc ecx
    and ecx, CAPACITY - 1
    mov [r8 + Q_HEAD], ecx
    dec dword [r8 + Q_COUNT]
    call queue_push
    call queue_unlock

    mov edi, r12d
    mov esi, ebx
    call process_pixels
    jmp .next
