import Foundation
import Darwin

struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

let limit = 128 * 1024 * 1024

func connectLocal() throws -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw Failure("Не удалось создать сокет") }
    var timeout = timeval(tv_sec: 15, tv_usec: 0)
    var one: Int32 = 1
    let size = socklen_t(MemoryLayout<timeval>.size)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(3490).bigEndian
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

func run() throws {
    let args = CommandLine.arguments
    guard (4...5).contains(args.count), let jobs = UInt8(args[3]), (1...8).contains(jobs) else {
        throw Failure("Usage: scan-client input.ppm output.pgm workers [threshold|median]")
    }
    let median = args.count == 5 && args[4] == "median"
    let threshold = args.count == 5 ? UInt8(args[4]) : nil
    if args.count == 5 && !median && threshold == nil { throw Failure("Порог должен быть от 0 до 255") }

    // Формат заголовка соответствует ToPPM и Tests/fixture.c
    let input = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
    guard let end = input.prefix(64).range(of: Data("\n255\n".utf8))?.upperBound,
          let header = String(data: input.prefix(end), encoding: .ascii) else {
        throw Failure("Ожидается PPM P6 от ToPPM")
    }
    let fields = header.split(whereSeparator: { $0.isWhitespace })
    guard fields.count == 4, fields[0] == "P6", fields[3] == "255",
          let w = Int(fields[1]), let h = Int(fields[2]), w > 0, h > 0,
          w <= limit / 3 / h, input.count - end == w * h * 3 else {
        throw Failure("Проверь размеры и длину RGB8 (максимум 128 МиБ)")
    }

    var request = Data("SCAN".utf8)
    request.append(contentsOf: [1, median ? 3 : (threshold == nil ? 1 : 2), jobs, threshold ?? 0])
    let id = UInt32.random(in: 0...UInt32.max)
    for value in [id, UInt32(w), UInt32(h), UInt32(w*h*3)] {
        withUnsafeBytes(of: value.littleEndian) { request.append(contentsOf: $0) }
    }
    let fd = try connectLocal()
    defer { close(fd) }
    try sendAll(fd, request)
    try sendAll(fd, input.dropFirst(end))
    let response = try receive(fd, 24)
    guard response.prefix(6) == request.prefix(6), response[8..<20] == request[8..<20] else {
        throw Failure("Ответ не соответствует заданию")
    }
    guard response[7] == 0 else { throw Failure("Ошибка сервиса, код \(response[7])") }
    let length = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self) }
    guard length.littleEndian == w*h, response[6] == min(Int(jobs), h) else {
        throw Failure("Неверные параметры результата")
    }
    var pgm = Data("P5\n\(w) \(h)\n255\n".utf8)
    pgm.append(try receive(fd, w*h))
    try pgm.write(to: URL(fileURLWithPath: args[2]), options: .withoutOverwriting)
    print("ID \(id), \(w) × \(h), процессов: \(response[6])")
}

do {
    try run()
} catch {
    let message = (error as? Failure)?.message ?? error.localizedDescription
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
