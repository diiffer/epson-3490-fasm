import Foundation
import Security

// Вызывать на последовательной очереди обработки.
final class Backend {
    private var service: Process?
    private var control: Int32 = -1
    private var session: ScanSession?
    private let binary: URL

    init(binary: URL) { self.binary = binary }

    private static func docker(_ args: [String]) throws -> (Int32, Process) {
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

    func stop() {
        if control >= 0 { close(control); control = -1 }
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
            "--name", name, "--network=none", "--read-only", "--user=65534:65534",
            "--cap-drop=ALL", "--security-opt=no-new-privileges", "--log-driver=none",
            "--memory=512m", "--memory-swap=512m", "--cpus=2", "--pids-limit=48",
            "--ulimit", "core=0:0", "-v", binary.path + ":/server:ro", "epson-fasm", "/server"
        ])
        service = p
        control = fd
        do {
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

    deinit { stop() }
}
