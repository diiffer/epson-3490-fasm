import Foundation
import Security

// Вызывать на последовательной очереди обработки.
final class Backend {
    private var service: Process?
    private let lock = NSLock()
    private var control: Int32 = -1
    private var session: ScanSession?
    private let binary: URL

    init(binary: URL) { self.binary = binary }

    private static func command(_ args: [String]) throws -> Process {
        let paths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                     "/Applications/Docker.app/Contents/Resources/bin/docker"]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw Failure("Установи Docker Desktop для обработки на FASM.")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["--context", "desktop-linux"] + args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin"
        p.environment = env
        p.standardError = FileHandle.nullDevice

        return p
    }

    private static func docker(_ args: [String]) throws -> (Int32, Process) {
        let p = try command(args)
        // Два конца одного локального канала. На Mac нет слушающего порта.
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
            throw Failure("Не удалось создать канал для Docker")
        }
        let child = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        defer { try? child.close() }
        p.standardInput = child
        p.standardOutput = child
        do {
            try configureChannel(pair[0])
            try p.run()
            return (pair[0], p)
        } catch {
            close(pair[0])
            throw error
        }
    }

    static func endpoint(name: String, token: Data) -> ScanSession {
        ScanSession(name: name, token: token) {
            try docker(["exec", "-i", name, "/server", "--relay"])
        }
    }

    var running: Bool { service?.isRunning == true }

    // Можно вызвать с главного потока даже во время запуска или обработки.
    func interrupt() {
        lock.lock()
        defer { lock.unlock() }
        if control >= 0 { shutdown(control, SHUT_RDWR) }
    }

    func stop() {
        lock.lock()
        if control >= 0 { close(control); control = -1 }
        lock.unlock()
        if let service, service.isRunning { service.terminate() }
        service = nil
        session = nil
    }

    func start(_ request: ScanRequest) throws -> ScanSession {
        try request.check()
        if let session, running { return session }
        stop()
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw Failure("Не удалось создать ключ сеанса")
        }
        let token = Data(bytes)
        let name = "scan-" + UUID().uuidString.lowercased()
        let (fd, p) = try Self.docker([
            "run", "--rm", "-i", "--init", "--pull=never", "--platform", "linux/amd64",
            "--label", "local.scanline.uid=\(getuid())", "--label", "local.scanline.pid=\(getpid())",
            "--name", name, "--network=none", "--read-only", "--user=65534:65534",
            "--cap-drop=ALL", "--security-opt=no-new-privileges", "--log-driver=none",
            "--memory=512m", "--memory-swap=512m", "--cpus=2", "--pids-limit=48",
            "--ulimit", "core=0:0", "-v", binary.path + ":/server:ro", "epson-fasm", "/server"
        ])
        service = p
        lock.lock()
        control = fd
        lock.unlock()
        do {
            try request.check()
            try sendAll(fd, token)
            let ready = Data("Listening on port 3490\n".utf8)
            guard try receive(fd, ready.count) == ready else { throw Failure("Сервис не готов") }
            try request.check()
            let endpoint = Self.endpoint(name: name, token: token)
            session = endpoint
            return endpoint
        } catch {
            stop()
            try request.check()
            throw Failure("Не удалось запустить изолированный сервер. Проверь Docker Desktop и образ epson-fasm.")
        }
    }

    static let sessionFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("scanline-cli-\(getuid()).session")

    // Удаляем только помеченные контейнеры этого пользователя с завершившимся владельцем.
    static func recover() {
        let format = #"{{.ID}} {{.Names}} {{.Label "local.scanline.pid"}} {{.Label "local.scanline.uid"}}"#
        guard let list = try? command(["ps", "-a", "--no-trunc", "--filter", "ancestor=epson-fasm",
                                      "--format", format]) else { return }
        let pipe = Pipe()
        list.standardOutput = pipe
        guard (try? list.run()) != nil else { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        list.waitUntilExit()
        guard list.terminationStatus == 0 else { return }
        var active = Set<String>()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard fields.count >= 2, fields[0].count == 64, fields[0].allSatisfy({ $0.isHexDigit }),
                  fields[1].hasPrefix("scan-"), UUID(uuidString: String(fields[1].dropFirst(5))) != nil else { continue }
            guard fields.count == 4, fields[3] == String(getuid()),
                  let pid = Int32(fields[2]), pid > 1, kill(pid, 0) != 0, errno == ESRCH else {
                active.insert(String(fields[1]))
                continue
            }
            guard let remove = try? command(["rm", "-f", String(fields[0])]) else { continue }
            remove.standardOutput = FileHandle.nullDevice
            if (try? remove.run()) != nil { remove.waitUntilExit() }
        }
        clearStaleKey(at: sessionFile, active: active)
    }

    static func clearStaleKey(at url: URL, active: Set<String>) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_EXLOCK | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o177777 == 0o100600,
              info.st_nlink == 1, info.st_size <= 73 else { return }
        if info.st_size >= 41 {
            var bytes = [UInt8](repeating: 0, count: 41)
            guard read(fd, &bytes, 41) == 41, let name = String(bytes: bytes, encoding: .ascii),
                  name.hasPrefix("scan-"), UUID(uuidString: String(name.dropFirst(5))) != nil,
                  !active.contains(name) else { return }
        }
        var current = stat()
        if lstat(url.path, &current) == 0 && current.st_ino == info.st_ino && current.st_dev == info.st_dev {
            unlink(url.path)
        }
    }

    deinit { stop() }
}
