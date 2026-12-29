import Foundation
import Darwin

struct Failure: LocalizedError {
    var errorDescription: String? { message }
    let message: String
    init(_ message: String) { self.message = message }
}

let limit = 128 * 1024 * 1024

enum FilterStep: UInt8, CaseIterable, Codable {
    case median = 3
    case clean = 5
    case binary = 2
    case otsu = 14
    case contrast = 15
    case sauvola = 16
    case sharpen = 17
    case gaussian = 18
    case sobel = 19
    case thicken = 20
    case thin = 21
    case invert = 22
    case automatic = 23
    case dust = 24
    case bleed = 25

    static let maxCount = 3
}

struct ScanSession {
    let name: String
    let token: Data
    let connect: () throws -> (Int32, Process)
}

func configureChannel(_ fd: Int32) throws {
    var timeout = timeval(tv_sec: 15, tv_usec: 0)
    var one: Int32 = 1
    let size = socklen_t(MemoryLayout<timeval>.size)
    guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
          setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0,
          setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
          setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 else {
        throw Failure("Не удалось настроить канал Docker")
    }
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
        case page = 12
        case histogram = 13
        case photos = 14
        case rgb = 15
        case fold = 16

        var replySize: Int {
            switch self {
            case .bounds, .deskew, .fold: return 16
            case .page: return 24
            case .histogram: return 258 * 4
            case .photos: return (1 + 16 * 5) * 4
            case .rgb: return 768 * 4
            }
        }
    }

    private let lock = NSLock()
    private var socketFD: Int32 = -1
    private var cancelled = false
    private var onCancel: (() -> Void)?

    func cancel() {
        lock.lock()
        cancelled = true
        if socketFD >= 0 { shutdown(socketFD, SHUT_RDWR) }
        let action = onCancel
        onCancel = nil
        lock.unlock()
        action?()
    }

    // Vision обрабатывает запрос синхронно. Отмену вызываем вне блокировки.
    func withCancellation(_ action: @escaping () -> Void, perform work: () throws -> Void) throws {
        lock.lock()
        if cancelled {
            lock.unlock()
            throw CancellationError()
        }
        onCancel = action
        lock.unlock()
        defer {
            lock.lock()
            onCancel = nil
            lock.unlock()
        }
        do { try work() }
        catch { try check(); throw error }
        try check()
    }

    func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }

    func process(_ rgb: Data, width w: Int, height h: Int, jobs: UInt8,
                 threshold: UInt8?, median: Bool, session: ScanSession,
                 analysis: Analysis? = nil, paper: Bool = false, pipeline: [FilterStep]? = nil,
                 batch: Bool = false, ocr: Bool = false, wide: Bool = false) throws -> Data {
        let bytes = wide ? 6 : 3
        guard !wide || (analysis == nil && !paper && !median && threshold == nil && !ocr && !batch && pipeline == nil)
        else { throw Failure("RGB16 поддерживает только перевод в серый") }
        guard w > 0, h > 0, w <= limit / bytes / h, rgb.count == w*h*bytes,
              (1...8).contains(jobs) else { throw Failure("Недопустимый размер кадра или число процессов") }
        guard session.token.count == 32, analysis == nil || max(w, h) <= 1600 else {
            throw Failure("Некорректные параметры обработки или ключ сеанса")
        }
        try check()
        let operation: UInt8
        if let pipeline {
            guard analysis == nil, !paper, !median, !ocr, pipeline.count <= FilterStep.maxCount,
                  batch || !pipeline.isEmpty,
                  Set(pipeline).count == pipeline.count, pipeline.contains(.binary) == (threshold != nil) else {
                throw Failure("Проверь порядок фильтров и порог бинаризации")
            }
            operation = batch ? 7 : 6
        } else {
            guard !batch, [threshold != nil, median, analysis != nil, paper, ocr].filter({ $0 }).count <= 1 else {
                throw Failure("Для нескольких фильтров выбери цепочку")
            }
            operation = wide ? 9 : analysis?.rawValue ?? (ocr ? 8 : paper ? 5 : median ? 3 : threshold == nil ? 1 : 2)
        }
        var request = Data("SCAN".utf8)
        request.append(contentsOf: [2, operation, jobs, threshold ?? 0])
        let id = UInt32.random(in: 0...UInt32.max)
        for value in [id, UInt32(w), UInt32(h), UInt32(w*h*bytes)] {
            withUnsafeBytes(of: value.littleEndian) { request.append(contentsOf: $0) }
        }
        if let pipeline {
            request.append(contentsOf: pipeline.map(\.rawValue))
            request.append(contentsOf: repeatElement(UInt8(0), count: FilterStep.maxCount - pipeline.count))
        }
        let (fd, relay) = try session.connect()
        lock.lock()
        socketFD = fd
        lock.unlock()
        defer {
            lock.lock()
            socketFD = -1
            close(fd)
            lock.unlock()
            if relay.isRunning { relay.terminate() }
        }
        try check()
        try sendAll(fd, session.token)
        guard try receive(fd, 1) == Data([2]) else { throw Failure("Сервер отклонил ключ сеанса") }
        try sendAll(fd, request)
        try sendAll(fd, rgb)
        // Сервер отводит до 45 секунд на все проходы. Допускаем задержку relay.
        if pipeline != nil || ocr {
            var timeout = timeval(tv_sec: 50, tv_usec: 0)
            let size = socklen_t(MemoryLayout<timeval>.size)
            guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0 else {
                throw Failure("Не удалось настроить ожидание цепочки")
            }
        }
        let response = try receive(fd, 24)
        if pipeline != nil || ocr { try configureChannel(fd) }
        guard response.prefix(6) == request.prefix(6), response[8..<20] == request[8..<20] else {
            throw Failure("Ответ не соответствует заданию")
        }
        guard response[7] == 0 else { throw Failure("Ошибка сервиса, код \(response[7])") }
        let length = response.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self) }
        let count = analysis?.replySize ?? (wide ? w*h*2 : w*h)
        guard length.littleEndian == count, response[6] == min(Int(jobs), h) else {
            throw Failure("Неверные параметры результата")
        }
        return try receive(fd, count)
    }
}
