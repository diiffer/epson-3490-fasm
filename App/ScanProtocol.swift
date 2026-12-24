import Foundation
import Darwin

struct Failure: LocalizedError {
    var errorDescription: String? { message }
    let message: String
    init(_ message: String) { self.message = message }
}

let limit = 128 * 1024 * 1024

func connectLocal(port: UInt16) throws -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Failure("Не удалось создать сокет") }
    var timeout = timeval(tv_sec: 15, tv_usec: 0)
    var one: Int32 = 1
    let size = socklen_t(MemoryLayout<timeval>.size)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &address) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard result == 0,
          setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0,
          setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
          setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 else {
        close(fd)
        throw Failure("Проверь запуск ./run_fasm.sh --server")
    }
    return fd
}

func sendAll(_ fd: Int32, _ data: Data) throws {
    try data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let n = send(fd, bytes.baseAddress! + offset, bytes.count - offset, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure("Не удалось передать данные") }
            offset += n
        }
    }
}

func receive(_ fd: Int32, _ count: Int) throws -> Data {
    var data = Data(count: count)
    try data.withUnsafeMutableBytes { bytes in
        var offset = 0
        while offset < count {
            let n = recv(fd, bytes.baseAddress! + offset, count - offset, 0)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure("Ответ прерван или истекло время ожидания") }
            offset += n
        }
    }
    return data
}


// Один экземпляр на запрос. Отмена прерывает блокирующий recv или send.
final class ScanRequest {
    enum Analysis: UInt8 {
        case bounds = 10
        case deskew = 11
    }

    private let lock = NSLock()
    private var socketFD: Int32 = -1
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        if socketFD >= 0 { shutdown(socketFD, SHUT_RDWR) }
        lock.unlock()
    }

    func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }

    func process(_ rgb: Data, width w: Int, height h: Int, jobs: UInt8,
                 threshold: UInt8?, median: Bool, port: UInt16 = 3490, analysis: Analysis? = nil, paper: Bool = false) throws -> Data {
        guard w > 0, h > 0, w <= limit / 3 / h, rgb.count == w*h*3,
              (1...8).contains(jobs) else { throw Failure("Недопустимый размер кадра или число процессов") }
        try check()
        var request = Data("SCAN".utf8)
        let filter: UInt8 = paper ? 5 : median ? 3 : threshold == nil ? 1 : 2
        request.append(contentsOf: [1, analysis?.rawValue ?? filter, jobs, threshold ?? 0])
        let id = UInt32.random(in: 0...UInt32.max)
        for value in [id, UInt32(w), UInt32(h), UInt32(w*h*3)] {
            withUnsafeBytes(of: value.littleEndian) { request.append(contentsOf: $0) }
        }
        let fd = try connectLocal(port: port)
        lock.lock()
        socketFD = fd
        lock.unlock()
        defer {
            lock.lock()
            socketFD = -1
            close(fd)
            lock.unlock()
        }
        try check()
        try sendAll(fd, request)
        try sendAll(fd, rgb)
        let response = try receive(fd, 24)
        guard response.prefix(6) == request.prefix(6), response[8..<20] == request[8..<20] else {
            throw Failure("Ответ не соответствует заданию")
        }
        guard response[7] == 0 else { throw Failure("Ошибка сервиса, код \(response[7])") }
        let length = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self) }
        let count = analysis == nil ? w*h : 16
        guard length.littleEndian == count, response[6] == min(Int(jobs), h) else {
            throw Failure("Неверные параметры результата")
        }
        return try receive(fd, count)
    }
}
