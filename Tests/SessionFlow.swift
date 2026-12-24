import Foundation
import Darwin

@main
struct SessionFlow {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.session")
        let name = "scan-" + UUID().uuidString.lowercased()
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_EXLOCK, 0o600)
        precondition(fd >= 0)
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: Data(name.utf8) + Data(count: 32))
        Backend.clearStaleKey(at: url, active: [])
        precondition(fm.fileExists(atPath: url.path))
        try file.close()
        Backend.clearStaleKey(at: url, active: [name])
        precondition(fm.fileExists(atPath: url.path))
        let link = dir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: url)
        Backend.clearStaleKey(at: link, active: [])
        precondition(fm.fileExists(atPath: link.path))
        Backend.clearStaleKey(at: url, active: [])
        precondition(!fm.fileExists(atPath: url.path))
        print("Active, locked, symlink and abandoned session checks OK")
        if CommandLine.arguments.contains("--recover") { Backend.recover() }
    }
}
