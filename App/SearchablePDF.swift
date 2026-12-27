import Foundation
import CoreGraphics
import CoreText
import PDFKit

enum SearchablePDF {
    static func export(_ pages: [OCRPage], to url: URL, check: () throws -> Void = {}) throws {
        let fm = FileManager.default
        guard !pages.isEmpty else { throw Failure("Добавь страницу") }
        guard url.isFileURL, !fm.fileExists(atPath: url.path) else { throw Failure("Выбери новое имя для PDF") }
        try check()
        let folder = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        var tmp = folder.appendingPathComponent("document.pdf")
        var raster = Set<Int>()
        for (i, page) in pages.enumerated() {
            // Обычная маска PDF скрывает поля, но оставляет их текст доступным поиску.
            if case .page(let sheet) = page.source, sheet.record.number > 0,
               sheet.record.crop != CGRect(x: 0, y: 0, width: 1, height: 1) { raster.insert(i) }
        }
        try write(pages, to: tmp, raster: raster, check: check)
        // При переносе некоторых встроенных шрифтов Quartz меняет кодировку букв.
        // Для таких страниц сохраняем видимый снимок и строки из исходного выделения.
        guard let pdf = PDFDocument(url: tmp) else { throw Failure("Не удалось проверить PDF") }
        let initialCount = raster.count
        for (i, page) in pages.enumerated() where !raster.contains(i) {
            guard let text = page.existingText else { continue }
            try check()
            if pdf.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) != text {
                raster.insert(i)
            }
        }
        if raster.count != initialCount {
            tmp = folder.appendingPathComponent("corrected.pdf")
            try write(pages, to: tmp, raster: raster, check: check)
        }
        try check()
        try fm.moveItem(at: tmp, to: url)
    }

    private static func write(_ pages: [OCRPage], to tmp: URL, raster: Set<Int>, check: () throws -> Void) throws {
        guard let ctx = CGContext(tmp as CFURL, mediaBox: nil, nil) else {
            throw Failure("Нет доступа к папке PDF")
        }
        do {
            defer { ctx.closePDF() }
            for (i, page) in pages.enumerated() {
                try check()
                try autoreleasepool { try draw(page, in: ctx, raster: raster.contains(i), check: check) }
            }
        }
        guard let pdf = CGPDFDocument(tmp as CFURL), pdf.numberOfPages == pages.count else {
            throw Failure("Не удалось записать PDF. Проверь свободное место.")
        }
    }

    private static func draw(_ page: OCRPage, in ctx: CGContext, raster: Bool, check: () throws -> Void) throws {
        let size: CGSize
        switch page.source {
        case .image(let frame):
            let dpi = frame.dpi.isFinite && frame.dpi > 0 ? frame.dpi : 72
            size = CGSize(width: Double(frame.w) * 72 / dpi, height: Double(frame.h) * 72 / dpi)
        case .page(let sheet):
            size = sheet.size
        }
        guard (0.1...144000).contains(size.width), (0.1...144000).contains(size.height) else {
            throw Failure("Недопустимый размер страницы")
        }
        var box = CGRect(origin: .zero, size: size)
        let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        ctx.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
        defer { ctx.endPDFPage() }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(box)
        var lines = page.lines
        var transform = CGAffineTransform(scaleX: size.width, y: size.height)
        if raster {
            ctx.draw(try page.source.raster().image, in: box)
            if page.existingText != nil {
                guard let (source, selection, mapping) = page.source.embeddedSelection() else {
                    throw Failure("Не удалось восстановить текст страницы")
                }
                // Поворачиваем и саму строку, чтобы поиск выделял нужное слово.
                transform = mapping.concatenating(transform)
                lines = selection.selectionsByLine().compactMap { part in
                    guard let text = part.string else { return nil }
                    return OCRLine(text: text, box: part.bounds(for: source))
                }
            }
        } else {
            switch page.source {
            case .image(let frame): ctx.draw(frame.image, in: box)
            case .page(let sheet): try sheet.draw(ctx)
            }
            guard page.existingText == nil else { return }
        }
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTLigatureAttributeName as String): 0
        ]
        // У Vision и PDF начало координат в левом нижнем углу.
        let visible = box.applying(transform.inverted())
        ctx.concatenate(transform)
        ctx.setTextDrawingMode(.invisible)
        for item in lines {
            try check()
            let bounds = item.box.intersection(visible)
            guard !bounds.isEmpty else { continue }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: item.text, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            guard width > 0, ascent + descent > 0 else { continue }
            ctx.saveGState()
            ctx.translateBy(x: bounds.minX, y: bounds.minY)
            ctx.scaleBy(x: bounds.width / width, y: bounds.height / (ascent + descent))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: 0, y: descent)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}
