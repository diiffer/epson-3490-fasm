import Foundation
import CoreGraphics
import ImageIO
import PDFKit

// Страницы одного PDF ссылаются на общую закрытую копию исходника.
struct PageRecord: Codable, Equatable {
    var id = UUID()
    var source = UUID()
    var number = 0
    var bookmark = false
    var turns = 0
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)

    func url(in folder: URL) -> URL {
        folder.appendingPathComponent(source.uuidString + (number == 0 ? ".png" : ".pdf"))
    }
}

final class SheetPage: Identifiable {
    let record: PageRecord
    var id: UUID { record.id }
    let file: URL
    let size: CGSize
    private let original: CGSize
    private(set) var thumbnail: CGImage!

    init(_ record: PageRecord, folder: URL, pdf: CGPDFDocument? = nil) throws {
        self.record = record
        file = record.url(in: folder)
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              (0...3).contains(record.turns), record.number >= 0,
              CGRect(x: 0, y: 0, width: 1, height: 1).contains(record.crop),
              !record.crop.isEmpty else { throw Failure("Повреждена страница PDF") }
        var bounds: CGSize
        if record.number == 0 {
            guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = info[kCGImagePropertyPixelWidth] as? Int,
                  let h = info[kCGImagePropertyPixelHeight] as? Int else { throw Failure("Повреждён снимок PDF") }
            try Frame.validate(w, h)
            let density = (info[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
            let dpi = density.isFinite && density > 0 ? density : 72
            bounds = CGSize(width: Double(w)*72/dpi, height: Double(h)*72/dpi)
        } else {
            guard let doc = pdf ?? CGPDFDocument(file as CFURL), record.number <= doc.numberOfPages,
                  let page = doc.page(at: record.number) else { throw Failure("Не удалось прочитать страницу") }
            bounds = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox)).size
            if page.rotationAngle % 180 != 0 { bounds = CGSize(width: bounds.height, height: bounds.width) }
        }
        original = bounds
        if record.turns % 2 == 1 { bounds = CGSize(width: bounds.height, height: bounds.width) }
        size = CGSize(width: bounds.width * record.crop.width, height: bounds.height * record.crop.height)
        guard size.width >= 0.1, size.height >= 0.1, max(bounds.width, bounds.height) <= 144000 else {
            throw Failure("Недопустимый размер страницы")
        }
        thumbnail = try render(maxSide: 240, pdf: pdf).image
    }

    func read() throws -> Frame { try Frame.load(file) }

    func edited(turns: Int = 0, crop: CGRect? = nil) throws -> SheetPage {
        var next = record
        next.id = UUID()
        for _ in 0..<((turns % 4 + 4) % 4) {
            let r = next.crop
            next.crop = CGRect(x: max(0, 1-r.maxY), y: r.minX, width: r.height, height: r.width)
            next.turns = (next.turns + 1) % 4
        }
        if let crop {
            let r = next.crop
            next.crop = CGRect(x: r.minX + r.width * crop.minX, y: r.minY + r.height * crop.minY,
                               width: r.width * crop.width, height: r.height * crop.height)
        }
        next.crop = next.crop.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return try SheetPage(next, folder: file.deletingLastPathComponent())
    }

    // Рамка задаётся от верхнего левого угла уже повёрнутого листа.
    func draw(_ ctx: CGContext, pdf: CGPDFDocument? = nil, compress: Bool = false) throws {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: CGRect(origin: .zero, size: size))
        let w = original.width, h = original.height
        let sideways = record.turns % 2 == 1
        ctx.translateBy(x: -record.crop.minX * (sideways ? h : w),
                        y: (record.crop.maxY - 1) * (sideways ? w : h))
        switch record.turns {
        case 1: ctx.translateBy(x: 0, y: w)
        case 2: ctx.translateBy(x: w, y: h)
        case 3: ctx.translateBy(x: h, y: 0)
        default: break
        }
        ctx.rotate(by: -CGFloat(record.turns) * .pi / 2)
        let box = CGRect(origin: .zero, size: original)
        if record.number > 0 {
            guard let doc = pdf ?? CGPDFDocument(file as CFURL), let page = doc.page(at: record.number) else {
                throw Failure("Страница PDF недоступна")
            }
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
            ctx.drawPDFPage(page)
        } else {
            let frame = try read()
            if compress {
                let data = try frame.jpeg()
                guard let provider = CGDataProvider(data: data as CFData),
                      let image = CGImage(jpegDataProviderSource: provider, decode: nil,
                                          shouldInterpolate: true, intent: .defaultIntent) else { throw Failure("Ошибка JPEG") }
                ctx.draw(image, in: box)
            } else { ctx.draw(frame.image, in: box) }
        }
    }

    func render(maxSide: CGFloat, pdf: CGPDFDocument? = nil) throws -> Frame {
        let scale = maxSide / max(size.width, size.height)
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        try Frame.validate(w, h)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Не хватает памяти для страницы") }
        ctx.scaleBy(x: CGFloat(w)/size.width, y: CGFloat(h)/size.height)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        try draw(ctx, pdf: pdf)
        guard let image = ctx.makeImage() else { throw Failure("Ошибка отрисовки") }
        return Frame(image: image, dpi: scale * 72)
    }
}

extension Frame {
    func jpeg() throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw Failure("Не удалось создать JPEG")
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.78,
                                                kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("Ошибка записи JPEG") }
        return data as Data
    }
}

final class PDFDraft {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Scanline/Drafts", isDirectory: true)
    private let folder: URL
    private var owner: Int32 = -1
    private var index: URL { folder.appendingPathComponent("pages.json") }
    private var records = [PageRecord]()
    var order: [UUID] { records.map(\.id) }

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

    private func prepare() throws {
        if owner < 0 {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try acquire(create: true)
            var url = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    func snapshot(_ frame: Frame) throws -> SheetPage {
        try prepare()
        let record = PageRecord()
        let file = record.url(in: folder)
        try frame.save(file)
        do { return try SheetPage(record, folder: folder) }
        catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func load(_ urls: [URL]) throws -> [SheetPage] {
        try prepare()
        var pages = [SheetPage]()
        var created = [URL]()
        do {
            for url in urls {
                guard url.isFileURL else { throw Failure("Выбери локальный файл") }
                if url.pathExtension.lowercased() != "pdf" {
                    let page = try autoreleasepool { try snapshot(Frame.load(url)) }
                    created.append(page.file)
                    pages.append(page)
                    continue
                }
                var record = PageRecord(number: 1)
                let file = record.url(in: folder)
                let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else { throw Failure("Выбери обычный PDF") }
                try FileManager.default.copyItem(at: url, to: file)
                created.append(file)
                guard let pdf = CGPDFDocument(file as CFURL), pdf.isUnlocked, pdf.allowsCopying,
                      pdf.numberOfPages > 0 else { throw Failure("PDF повреждён или защищён от копирования") }
                let marks = Self.bookmarks(file)
                for n in 1...pdf.numberOfPages {
                    record.id = UUID()
                    record.number = n
                    record.bookmark = marks.contains(n)
                    pages.append(try autoreleasepool { try SheetPage(record, folder: folder, pdf: pdf) })
                }
            }
            return pages
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    private static func bookmarks(_ file: URL) -> Set<Int> {
        guard let doc = PDFDocument(url: file), let root = doc.outlineRoot else { return [] }
        var result = Set<Int>()
        for i in 0..<root.numberOfChildren {
            guard let item = root.child(at: i),
                  let page = (item.destination ?? (item.action as? PDFActionGoTo)?.destination)?.page else { continue }
            let index = doc.index(for: page)
            if index < doc.pageCount { result.insert(index + 1) }
        }
        return result
    }

    // Пустой индекс означает, что восстановление не требуется.
    func checkpoint(_ pages: [SheetPage], changed: Bool, retaining: [SheetPage] = []) throws {
        guard owner >= 0 else { return }
        let current = pages.map(\.record)
        try JSONEncoder().encode(changed ? current : []).write(to: index, options: .atomic)
        records = current
        let keep = Set((pages + retaining).map { $0.file.lastPathComponent })
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            guard !keep.contains(name), name.hasSuffix(".png") || name.hasSuffix(".pdf"),
                  UUID(uuidString: String(name.dropLast(4))) != nil else { continue }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    static func recoverable(root: URL = PDFDraft.root) -> [PDFDraft] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            guard UUID(uuidString: url.lastPathComponent) != nil else { return nil }
            let draft = PDFDraft(folder: url)
            guard (try? draft.acquire()) != nil else { return nil }
            let data: Data
            do { data = try Data(contentsOf: draft.index) }
            catch CocoaError.fileReadNoSuchFile { data = Data() }
            catch { return nil }
            if let records = try? JSONDecoder().decode([PageRecord].self, from: data) {
                // Только корректный пустой индекс разрешает очистить папку.
                if records.isEmpty {
                    draft.clean()
                    return nil
                }
                draft.records = records
            } else if let ids = try? JSONDecoder().decode([UUID].self, from: data) {
                draft.records = ids.map { PageRecord(id: $0, source: $0) }
            } else {
                // При повреждении индекса нельзя пропускать недоступные исходники.
                guard let names = try? fm.contentsOfDirectory(atPath: url.path) else { return nil }
                for name in names.sorted() {
                    guard name.hasSuffix(".png") || name.hasSuffix(".pdf"),
                          let id = UUID(uuidString: String(name.dropLast(4))) else { continue }
                    let file = url.appendingPathComponent(name)
                    guard let attrs = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                          attrs.isRegularFile == true, attrs.isSymbolicLink != true else { return nil }
                    if name.hasSuffix(".png") {
                        draft.records.append(PageRecord(id: id, source: id))
                    } else {
                        guard let pdf = CGPDFDocument(file as CFURL), pdf.numberOfPages > 0 else { return nil }
                        for i in 0..<pdf.numberOfPages { draft.records.append(PageRecord(source: id, number: i+1)) }
                    }
                }
                guard !draft.records.isEmpty else { return nil }
            }
            return draft
        }
    }

    func restore() throws -> [SheetPage] {
        try records.map { record in
            try autoreleasepool { try SheetPage(record, folder: folder) }
        }
    }

    static func export(_ pages: [SheetPage], to url: URL, compress: Bool = false) throws {
        guard !pages.isEmpty else { throw Failure("Добавь страницу") }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure("Выбери новое имя для PDF") }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let ctx = CGContext(tmp as CFURL, mediaBox: nil, nil) else {
            throw Failure("Нет доступа к папке PDF")
        }
        do {
            for page in pages {
                try autoreleasepool {
                    var box = CGRect(origin: .zero, size: page.size)
                    let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                    ctx.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
                    ctx.setFillColor(gray: 1, alpha: 1)
                    ctx.fill(box)
                    defer { ctx.endPDFPage() }
                    try page.draw(ctx, compress: compress)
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

extension PDFDraft {
    func importHistory(_ groups: [[PageRecord]], from source: URL, job: ScanRequest) throws -> [[SheetPage]] {
        if groups.allSatisfy(\.isEmpty) { return groups.map { _ in [] } }
        try prepare()
        var files = Set<String>()
        var pages = [UUID:SheetPage]()
        return try groups.map { group in
            guard Set(group.map(\.id)).count == group.count else { throw Failure("Повтор страницы проекта") }
            return try group.map { record in
                try job.check()
                if let page = pages[record.id] {
                    guard page.record == record else { throw Failure("Неверная история страниц") }
                    return page
                }
                let input = record.url(in: source)
                if files.insert(input.lastPathComponent).inserted {
                    let info = try input.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true else {
                        throw Failure("Проверь файлы проекта")
                    }
                    try FileManager.default.copyItem(at: input, to: record.url(in: folder))
                }
                let page = try SheetPage(record, folder: folder)
                pages[record.id] = page
                return page
            }
        }
    }
}
