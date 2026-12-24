import Foundation

// Вызывать на последовательной очереди обработки.
final class Backend {
    private var service: Process?
    private var port: UInt16?
    private let name = "scan-" + UUID().uuidString.lowercased()
    private let binary: URL

    init(binary: URL) { self.binary = binary }

    private func docker(_ args: [String]) throws -> Process {
        let paths = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                     "/Applications/Docker.app/Contents/Resources/bin/docker"]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw Failure("Установи Docker Desktop для обработки на FASM.")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin"
        p.environment = env
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        return p
    }

    func stop() {
        if let service, service.isRunning { service.terminate() }
        service = nil
        port = nil
    }

    func start(_ request: ScanRequest) throws -> UInt16 {
        if let port, service?.isRunning == true { return port }
        try request.check()
        let p = try docker(["run", "--rm", "--init", "--pull=never", "--platform", "linux/amd64",
                            "--name", name, "-p", "127.0.0.1::3490",
                            "-v", binary.path + ":/server:ro", "epson-fasm", "/server", "--docker"])
        try p.run()
        service = p
        do {
            for _ in 0..<45 {
                try request.check()
                guard p.isRunning else { break }
                Thread.sleep(forTimeInterval: 0.2)
                let query = try docker(["port", name, "3490/tcp"])
                let pipe = Pipe()
                query.standardOutput = pipe
                try query.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                query.waitUntilExit()
                let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("127.0.0.1:"), let number = UInt16(line.dropFirst(10)),
                   let fd = try? connectLocal(port: number) {
                    close(fd)
                    port = number
                    return number
                }
            }
            throw Failure("Сервис FASM недоступен. Запусти Docker Desktop и проверь наличие образа epson-fasm.")
        } catch {
            stop()
            throw error
        }
    }

    deinit { stop() }
}
