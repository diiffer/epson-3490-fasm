import AppKit
import PDFKit

enum PDFTool: String, CaseIterable {
    case read = "Поиск"
    case note = "Заметка"
    case ink = "Подпись"
    case redact = "Удаление"

    var icon: String {
        switch self {
        case .read: return "magnifyingglass"
        case .note: return "note.text"
        case .ink: return "signature"
        case .redact: return "rectangle.fill"
        }
    }
}

// Отдельная копия. Поворот и рамка уже учтены при сборке черновика.
final class PDFEdition {
    let document: PDFDocument
    private(set) var marks = [Int: [CGRect]]()
    private var undo = [() -> Void]()
    var canUndo: Bool { !undo.isEmpty }
    var redacting: Bool { !marks.isEmpty }

    init(_ pages: [SheetPage]) throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: path) }
        let url = path.appendingPathComponent("working.pdf")
        try PDFDraft.export(pages, to: url)
        guard let pdf = try PDFDocument(data: Data(contentsOf: url, options: .alwaysMapped)),
              pdf.pageCount == pages.count else { throw Failure("Не удалось собрать документ") }
        // PDFKit может пропустить новое оглавление у документа, прочитанного с диска.
        // Копируем страницы в новый документ до создания первой закладки.
        document = PDFDocument()
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i)?.copy() as? PDFPage else {
                throw Failure("Не удалось скопировать страницу")
            }
            document.insert(page, at: i)
        }
    }

    private func page(_ i: Int) throws -> PDFPage {
        guard i >= 0, i < document.pageCount, let p = document.page(at: i) else {
            throw Failure("Страница недоступна")
        }
        return p
    }

    func revert() { undo.popLast()?() }

    func bookmark(_ index: Int, title: String) throws {
        let p = try page(index)
        guard !title.isEmpty else { throw Failure("Укажи название закладки") }
        let root = document.outlineRoot ?? PDFOutline()
        let child = PDFOutline()
        child.label = title
        child.destination = PDFDestination(page: p, at: CGPoint(x: 0,y: p.bounds(for: .mediaBox).maxY))
        root.insertChild(child, at: root.numberOfChildren)
        document.outlineRoot = root
        undo.append { child.removeFromParent() }
    }

    private func annotate(_ list: [(PDFPage,PDFAnnotation)]) {
        for (page,annotation) in list {
            page.addAnnotation(annotation)
            annotation.userName = "Scanline"
        }
        undo.append { for (page,annotation) in list { page.removeAnnotation(annotation) } }
    }

    func note(_ index: Int, at point: CGPoint, text: String) throws {
        let page = try page(index)
        guard !text.isEmpty else { throw Failure("Введи текст заметки") }
        let b = page.bounds(for: .mediaBox)
        let bounds = CGRect(x: min(max(point.x,b.minX),b.maxX-20),
                            y: min(max(point.y,b.minY),b.maxY-20), width: 20, height: 20)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = text
        annotation.color = .systemYellow
        annotation.iconType = .note
        annotate([(page,annotation)])
    }

    func signature(_ index: Int, points: [CGPoint]) throws {
        let page = try page(index)
        let box = page.bounds(for: .mediaBox)
        guard points.count > 1, points.allSatisfy({ box.contains($0) }) else {
            throw Failure("Нарисуй подпись внутри страницы")
        }
        let path = NSBezierPath()
        path.move(to: points[0])
        for point in points.dropFirst() { path.line(to: point) }
        let bounds = path.bounds.insetBy(dx: -2,dy: -2)
        path.transform(using: AffineTransform(translationByX: -bounds.minX, byY: -bounds.minY))
        let ink = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        ink.color = .systemBlue
        let border = PDFBorder()
        border.lineWidth = 1.8
        ink.border = border
        ink.add(path)
        annotate([(page,ink)])
    }

    func stamp(watermark: String? = nil, start: Int = 1) throws {
        guard (1...999999).contains(start), watermark?.isEmpty != true else { throw Failure("Проверь текст или номер") }
        let list = try (0..<document.pageCount).map { i in
            let p = try page(i)
            let b = p.bounds(for: .mediaBox)
            let label = watermark ?? String(i+start)
            let font = NSFont.systemFont(ofSize: 24, weight: .medium)
            let length = (label as NSString).size(withAttributes: [.font: font]).width
            let size = min(watermark == nil ? 12 : b.width/12, 22*b.width/max(1,length), b.height/8)
            let bounds = CGRect(x: 0, y: watermark == nil ? b.height*0.02 : b.midY-size,
                                width: b.width, height: size*2)
            let text = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            text.font = NSFont.systemFont(ofSize: size, weight: .medium)
            text.color = .clear
            text.fontColor = watermark == nil ? .black : NSColor.gray.withAlphaComponent(0.45)
            text.contents = label
            text.alignment = .center
            text.shouldPrint = true
            return (p,text)
        }
        annotate(list)
    }

    func mask(_ index: Int, rect: CGRect) throws {
        let p = try page(index)
        let rect = rect.standardized.intersection(p.bounds(for: .mediaBox))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { throw Failure("Выдели область на странице") }
        let cover = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
        cover.color = .black
        cover.interiorColor = .black
        p.addAnnotation(cover)
        cover.userName = "Scanline"
        marks[index,default: []].append(rect)
        undo.append { [weak self] in
            p.removeAnnotation(cover)
            self?.marks[index]?.removeLast()
            if self?.marks[index]?.isEmpty == true { self?.marks[index] = nil }
        }
    }

    // В новый документ попадают только готовые RGB-изображения. Вся страница
    // рисуется заново, выбранные пиксели затираются до добавления в PDF.
    private func flatten(to url: URL, check: () throws -> Void) throws {
        guard let out = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw Failure("Не удалось создать PDF")
        }
        defer { out.closePDF() }
        for i in 0..<document.pageCount {
            try check()
            try autoreleasepool {
                let p = try page(i)
                var box = p.bounds(for: .mediaBox)
                guard box.origin == .zero, p.rotation == 0, (1...100000).contains(box.width),
                      (1...100000).contains(box.height) else { throw Failure("Проверь размер страницы") }
                let scale = min(300/72,6000/max(box.width,box.height))
                let width = Int(ceil(box.width*scale)), height = Int(ceil(box.height*scale))
                guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw Failure("Недостаточно памяти для страницы") }
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(CGRect(x: 0,y: 0,width: width,height: height))
                ctx.saveGState()
                let sx = CGFloat(width)/box.width, sy = CGFloat(height)/box.height
                ctx.scaleBy(x: sx,y: sy)
                p.draw(with: .mediaBox, to: ctx)
                ctx.restoreGState()
                ctx.setShouldAntialias(false)
                ctx.setFillColor(gray: 0, alpha: 1)
                for rect in marks[i] ?? [] {
                    let mapped = rect.applying(CGAffineTransform(scaleX: sx,y: sy))
                    ctx.fill(mapped.integral.insetBy(dx: -1,dy: -1))
                }
                try check()
                guard let image = ctx.makeImage() else { throw Failure("Не удалось подготовить лист") }
                let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                out.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
                out.draw(image, in: box)
                out.endPDFPage()
            }
        }
    }

    func export(_ url: URL, check: () throws -> Void = {}) throws {
        let fm = FileManager.default
        guard url.isFileURL, !fm.fileExists(atPath: url.path) else { throw Failure("Выбери новое имя для PDF") }
        let folder = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("copy.pdf")
        try check()
        if redacting { try flatten(to: file, check: check) }
        else if !document.write(to: file) { throw Failure("Не удалось сохранить PDF") }
        try check()
        guard let test = PDFDocument(url: file), test.pageCount == document.pageCount else {
            throw Failure("Проверь место для PDF")
        }
        if redacting {
            guard test.outlineRoot == nil else { throw Failure("В документе остались закладки") }
            for i in 0..<test.pageCount {
                try check()
                guard let p = test.page(at: i), p.annotations.isEmpty, p.numberOfCharacters == 0 else {
                    throw Failure("Не удалось исключить текст и аннотации из копии")
                }
            }
        }
        try fm.moveItem(at: file, to: url)
    }
}
