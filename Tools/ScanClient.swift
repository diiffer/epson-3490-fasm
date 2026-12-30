import Foundation
import Darwin
import AppKit

// Только для двух терминалов. Приложение хранит ключ исключительно в памяти.
private let sessionFile = Backend.sessionFile

private func serve() throws {
    Backend.recover()
    let binary = URL(fileURLWithPath: "build/server")
    let backend = Backend(binary: binary)
    defer { backend.stop() }
    let session = try backend.start(ScanRequest())
    let fd = open(sessionFile.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
        throw Failure("Уже есть сеанс CLI. Если процесс аварийно завершился, проверь " + sessionFile.path)
    }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { unlink(sessionFile.path); try? file.close() }
    try file.write(contentsOf: Data(session.name.utf8) + session.token)
    var stopped = false
    let center = NSWorkspace.shared.notificationCenter
    let observer = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
        backend.interrupt()
    }
    defer { center.removeObserver(observer) }
    let signals = [SIGINT, SIGTERM, SIGHUP].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { stopped = true }
        source.resume()
        return source
    }
    defer { signals.forEach { $0.cancel() } }
    print("Scanline готов. TCP 3490 доступен только внутри контейнера.")
    fflush(stdout)
    while backend.running && !stopped {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }
}

private func clientSession() throws -> ScanSession {
    let fd = open(sessionFile.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw Failure("Запусти ./run_fasm.sh --server") }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o177777 == 0o100600,
          info.st_size == 73,
          let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 73),
          data.count == 73, let name = String(data: data.prefix(41), encoding: .ascii),
          name.hasPrefix("scan-"), UUID(uuidString: String(name.dropFirst(5))) != nil else {
        throw Failure("Некорректный файл сеанса CLI")
    }
    return Backend.endpoint(name: name, token: Data(data.suffix(32)))
}


func run() throws {
    let args = CommandLine.arguments
    if args.count == 2 && args[1] == "--server" { return try serve() }
    guard (4...5).contains(args.count), let jobs = UInt8(args[3]), (1...8).contains(jobs) else {
        throw Failure("Usage: scan-client input.ppm output.pgm workers [median,clean,128]")
    }
    var steps = [FilterStep]()
    var threshold: UInt8?
    if args.count == 5 {
        for part in args[4].components(separatedBy: ",") {
            switch part {
            case "median": steps.append(.median)
            case "clean": steps.append(.clean)
            case "otsu": steps.append(.otsu)
            case "contrast": steps.append(.contrast)
            case "sauvola": steps.append(.sauvola)
            case "sharpen": steps.append(.sharpen)
            case "gaussian": steps.append(.gaussian)
            case "sobel": steps.append(.sobel)
            case "thicken": steps.append(.thicken)
            case "thin": steps.append(.thin)
            case "auto": steps.append(.automatic)
            case "dust": steps.append(.dust)
            case "bleed": steps.append(.bleed)
            case "invert": steps.append(.invert)
            default:
                guard let value = UInt8(part) else { throw Failure("Неизвестный фильтр или порог вне 0…255") }
                threshold = value
                steps.append(.binary)
            }
        }
        guard steps.count <= FilterStep.maxCount else { throw Failure("Допустимо до трёх шагов") }
        guard Set(steps).count == steps.count else { throw Failure("Фильтры не должны повторяться") }
    }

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

    let pixels = try ScanRequest().process(input.dropFirst(end), width: w, height: h,
                                           jobs: jobs, threshold: threshold, median: false,
                                           session: try clientSession(), pipeline: steps.isEmpty ? nil : steps)
    var pgm = Data("P5\n\(w) \(h)\n255\n".utf8)
    pgm.append(pixels)
    try pgm.write(to: URL(fileURLWithPath: args[2]), options: .withoutOverwriting)
    print("\(w) × \(h), процессов: \(min(Int(jobs), h))")
}

@main
struct ScanCLI {
    static func main() {
        do {
            try run()
        } catch {
            let message = (error as? Failure)?.message ?? error.localizedDescription
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
