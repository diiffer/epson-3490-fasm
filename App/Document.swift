import Foundation
import CoreGraphics
import ImageIO

final class SheetPage: Identifiable {
    let id = UUID()
    let thumbnail: CGImage
    let size: CGSize
    private let file: URL

    init(_ frame: Frame, folder: URL) throws {
        file = folder.appendingPathComponent(id.uuidString + ".png")
        let dpi = frame.dpi.isFinite && frame.dpi > 0 ? frame.dpi : 72
        size = CGSize(width: Double(frame.w)*72/dpi, height: Double(frame.h)*72/dpi)
        try frame.save(file)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 360]
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            try? FileManager.default.removeItem(at: file)
            throw Failure("Не удалось создать миниатюру")
        }
        thumbnail = image
    }

    func read() throws -> Frame { try Frame.load(file) }

    deinit { try? FileManager.default.removeItem(at: file) }
}

final class PDFDraft {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Scanline-" + UUID().uuidString)

    func snapshot(_ frame: Frame) throws -> SheetPage {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return try SheetPage(frame, folder: folder)
    }

    static func export(_ pages: [SheetPage], to url: URL) throws {
        guard !pages.isEmpty else { throw Failure("Добавь страницу") }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let ctx = CGContext(tmp as CFURL, mediaBox: nil, nil) else {
            throw Failure("Нет доступа к папке PDF")
        }
        do {
            for page in pages {
                try autoreleasepool {
                    let frame = try page.read()
                    var box = CGRect(origin: .zero, size: page.size)
                    let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                    ctx.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
                    ctx.setFillColor(gray: 1, alpha: 1)
                    ctx.fill(box)
                    ctx.draw(frame.image, in: box)
                    ctx.endPDFPage()
                }
            }
        } catch {
            ctx.closePDF()
            throw error
        }
        ctx.closePDF()
        guard let pdf = CGPDFDocument(tmp as CFURL), pdf.numberOfPages == pages.count else {
            throw Failure("Не удалось записать PDF. Проверь свободное место.")
        }
        try FileManager.default.moveItem(at: tmp, to: url)
    }

    func clean() { try? FileManager.default.removeItem(at: folder) }
    deinit { clean() }
}
