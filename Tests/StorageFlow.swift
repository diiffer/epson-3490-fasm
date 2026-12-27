import Foundation
import CoreGraphics

@main
struct StorageFlow {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let ctx = CGContext(data: nil, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let frame = Frame(image: ctx.makeImage()!, dpi: 300)
        try Frame.checkSpace(bytes: 100, available: 100)
        try Frame.checkSpace(bytes: 100, available: nil)
        do { try Frame.checkSpace(bytes: 100, available: 99); fatalError("Capacity") } catch is Failure {}
        let url = folder.appendingPathComponent("page.png")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        do { try frame.save(url); fatalError("Write to read-only folder") } catch {}
        let remaining = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(remaining.isEmpty)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        for i in 1...10 {
            let file = folder.appendingPathComponent("page-\(i).png")
            try frame.save(file)
            let saved = try Frame.load(file)
            precondition(saved.w == 200 && saved.h == 300 && abs(saved.dpi-300) < 1)
        }
        let files = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(files.count == 10)
        print("Capacity guard, write denial and ten image round trips OK")
    }
}
