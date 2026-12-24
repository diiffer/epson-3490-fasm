import Foundation
import CoreGraphics
import ImageIO

final class SheetPage: Identifiable {
    let id: UUID
    let thumbnail: CGImage
    let size: CGSize
    private let file: URL

    convenience init(_ frame: Frame, folder: URL) throws {
        let id = UUID()
        let url = folder.appendingPathComponent(id.uuidString + ".png")
        try frame.save(url)
        do { try self.init(id: id, folder: folder, frame: frame) }
        catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    init(id: UUID, folder: URL, frame: Frame? = nil) throws {
        self.id = id
        file = folder.appendingPathComponent(id.uuidString + ".png")
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else { throw Failure("Повреждена страница PDF") }
        let frame = try frame ?? Frame.load(file)
        let dpi = frame.dpi.isFinite && frame.dpi > 0 ? frame.dpi : 72
        size = CGSize(width: Double(frame.w)*72/dpi, height: Double(frame.h)*72/dpi)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 360]
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw Failure("Не удалось создать миниатюру")
        }
        thumbnail = image
    }

    func read() throws -> Frame { try Frame.load(file) }
}

final class PDFDraft {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Scanline/Drafts", isDirectory: true)
    private let folder: URL
    private var owner: Int32 = -1
    private var index: URL { folder.appendingPathComponent("pages.json") }
    private(set) var order = [UUID]()

    init(root: URL = PDFDraft.root) {
        folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private init(folder: URL) { self.folder = folder }

    private func acquire(create: Bool = false) throws {
        guard owner < 0 else { return }
        var dir = stat()
        guard lstat(folder.path, &dir) == 0, dir.st_uid == getuid(),
              dir.st_mode & 0o177777 == 0o040700 else { throw Failure("Недоступная папка PDF") }
        owner = open(folder.appendingPathComponent("owner").path,
                     (create ? O_CREAT : 0) | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600)
        guard owner >= 0 else { throw Failure("Черновик открыт в другом окне") }
    }

    func snapshot(_ frame: Frame) throws -> SheetPage {
        if owner < 0 {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try acquire(create: true)
            var url = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return try SheetPage(frame, folder: folder)
    }

    // Пустой индекс означает, что восстановление не требуется.
    func checkpoint(_ pages: [SheetPage], changed: Bool) throws {
        guard owner >= 0 else { return }
        let ids = pages.map(\.id)
        let saved = changed ? ids : []
        try JSONEncoder().encode(saved).write(to: index, options: .atomic)
        let keep = Set(ids)
        for id in order where !keep.contains(id) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(id.uuidString + ".png"))
        }
        order = ids
    }

    static func recoverable(root: URL = PDFDraft.root) -> [PDFDraft] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            guard UUID(uuidString: url.lastPathComponent) != nil else { return nil }
            let draft = PDFDraft(folder: url)
            guard (try? draft.acquire()) != nil else { return nil }
            if let data = try? Data(contentsOf: draft.index),
               let ids = try? JSONDecoder().decode([UUID].self, from: data) {
                draft.order = ids
            } else {
                // Если запись индекса прервалась, оставляем уцелевшие PNG.
                let names = try? fm.contentsOfDirectory(atPath: url.path)
                guard let names else { return nil }
                draft.order = names.sorted().compactMap {
                    $0.hasSuffix(".png") ? UUID(uuidString: String($0.dropLast(4))) : nil
                }
            }
            if draft.order.isEmpty {
                draft.clean()
                return nil
            }
            return draft
        }
    }

    func restore() -> [SheetPage] {
        order.compactMap { id in
            autoreleasepool { try? SheetPage(id: id, folder: folder) }
        }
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

    func clean() {
        guard owner >= 0 else { return }
        try? FileManager.default.removeItem(at: folder)
        close(owner)
        owner = -1
    }

    deinit { if owner >= 0 { close(owner) } }
}
