import AppKit

// Отдельный экземпляр через Launch Services без сканера и восстановления пользовательских черновиков.
@main
struct LaunchFlow {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 2 || (CommandLine.arguments.count == 3 && CommandLine.arguments.last == "--private") else { fatalError("Expected Scanline.app") }
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        guard Bundle(url: url)?.bundleIdentifier == "local.scanline.epson3490" else { fatalError("Unexpected app") }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.addsToRecentItems = false
        config.arguments = ["--offline"] + (CommandLine.arguments.contains("--private") ? ["--private"] : [])
        config.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let running = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard running.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else {
            fatalError("Unexpected application instance")
        }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let ready = running.isFinishedLaunching && !running.isTerminated
        guard running.terminate() else { fatalError("Test app did not accept termination") }
        for _ in 0..<50 where !running.isTerminated { try await Task.sleep(nanoseconds: 100_000_000) }
        precondition(ready && running.isTerminated)
        print("Launch Services offline startup and normal exit OK")
    }
}
