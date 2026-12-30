import AppKit
import CoreText

struct BookSpread: Identifiable {
    let id: UUID
    let preview: Frame
    let fraction: Double
    let detected: Bool

    static func find(_ tab: ScanTab, processor: ImageProcessor) throws -> BookSpread {
        try processor.job.check()
        let source = try tab.readSource()
        guard min(source.w,source.h) >= 32 else { throw Failure("Разворот слишком мал") }
        let preview = try Edits().apply(to: source, maxSide: 1440)
        let v = try processor.analyze(preview, mode: .fold)
        guard v.count == 4, v[0] >= 0, v[0] < preview.w, (0...255).contains(v[1]) else {
            throw Failure("Некорректная координата сгиба")
        }
        let found = v[1] >= 24
        return BookSpread(id: tab.id, preview: preview, fraction: found ? Double(v[0])/Double(preview.w) : 0.5,
                          detected: found)
    }
}

struct BookOptions {
    var fraction = 0.5
    var reversed = false
    var shadow = true
    var straighten = true
    var numbered = false
    var start = 1

    func pages(_ source: Frame, processor: ImageProcessor, draft: PDFDraft) throws -> [SheetPage] {
        let job = processor.job
        try job.check()
        guard (0.15...0.85).contains(fraction), (1...99998).contains(start), min(source.w,source.h) >= 32
        else { throw Failure("Проверь положение сгиба и номер страницы") }
        let cut = Int((Double(source.w)*fraction).rounded())
        var result = [SheetPage]()
        do {
            for right in [reversed, !reversed] {
                let item = try autoreleasepool { () throws -> SheetPage in
                    try job.check()
                    let rect = CGRect(x: right ? cut : 0, y: 0, width: right ? source.w-cut : cut, height: source.h)
                    guard let page = source.image.cropping(to: rect) else { throw Failure("Не удалось разделить разворот") }
                    var frame = Frame(image: page, dpi: source.dpi)
                    if shadow { frame = try lighten(frame, right: right, job: job) }
                    var angle = 0.0
                    if straighten {
                        let small = try Edits().apply(to: frame, maxSide: 1200)
                        let info = try processor.analyze(small, mode: .deskew)
                        guard let k = info.first, (-90...90).contains(k) else { throw Failure("Проверь наклон страницы") }
                        angle = atan(Double(k)/512)
                    }
                    try job.check()
                    if numbered || angle != 0 {
                        frame = try compose(frame, angle: angle, number: numbered ? start+result.count : nil)
                    }
                    try job.check()
                    return try draft.snapshot(frame)
                }
                result.append(item)
            }
            try job.check()
            return result
        } catch {
            for item in result { try? FileManager.default.removeItem(at: item.file) }
            throw error
        }
    }

    // Оцениваем фон по светлым пикселям столбца. Дальше от сгиба ослабляем поправку.
    private func lighten(_ page: Frame, right: Bool, job: ScanRequest) throws -> Frame {
        let w = page.w, h = page.h
        let band = max(1,w/6)
        var rgb = try page.rgb(job)
        try rgb.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for d in 0..<band {
                if d%8 == 0 { try job.check() }
                let x = right ? d : w-d-1
                var hist = [Int](repeating: 0, count: 256)
                var n = 0
                for y in stride(from: 0, to: h, by: max(1,h/1000)) {
                    hist[Int(bytes[3*(y*w+x)+1])] += 1
                    n += 1
                }
                var bright = 255, count = 0
                while bright > 0 {
                    count += hist[bright]
                    if count*5 >= n { break }
                    bright -= 1
                }
                guard bright >= 65 && bright < 245 else { continue }
                let gain = (250-bright)*(band-d)/band
                for y in 0..<h {
                    let i = (y*w+x)*3
                    for k in i...i+2 {
                        let v = Int(bytes[k])
                        bytes[k] = UInt8(clamping: v + v*gain/bright)
                    }
                }
            }
        }
        return try Frame.fromRGB(rgb, width: w, height: h, dpi: page.dpi)
    }

    // Рамку расширяем под поворот, номер печатаем на дополнительном поле.
    func compose(_ frame: Frame, angle: Double, number: Int?) throws -> Frame {
        let w = CGFloat(frame.w), h = CGFloat(frame.h)
        let c = abs(cos(angle)), s = abs(sin(angle))
        let width = Int(ceil(w*c+h*s)), height = Int(ceil(w*s+h*c))
        let fontSize = min(160,max(9,w/46))
        let footer = number == nil ? 0 : Int(ceil(2.5*fontSize))
        try Frame.validate(width, height+footer)
        guard let ctx = CGContext(data: nil, width: width, height: height+footer,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Недостаточно памяти для страницы") }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height+footer))
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(width)/2, y: CGFloat(footer)+CGFloat(height)/2)
        ctx.rotate(by: angle)
        ctx.interpolationQuality = .high
        ctx.draw(frame.image, in: CGRect(x: -w/2, y: -h/2, width: w, height: h))
        ctx.restoreGState()
        if let number {
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let label = NSAttributedString(string: String(number), attributes: [.font: font, .foregroundColor: NSColor.black])
            let line = CTLineCreateWithAttributedString(label)
            let length = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: (CGFloat(width)-length)/2, y: fontSize*0.9)
            CTLineDraw(line, ctx)
        }
        guard let image = ctx.makeImage() else { throw Failure("Не удалось выровнять страницу") }
        return Frame(image: image, dpi: frame.dpi)
    }
}

extension Workspace {
    func findBook() {
        guard let tab = active, task == nil, !cropping, !showingBed, !batchActive else { return }
        let job = ScanRequest()
        request = job
        task = "Поиск сгиба · \(engineName)…"
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: UInt8(jobs), job: job)
        queue.async {
            let result = Result { try BookSpread.find(tab, processor: processor) }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do {
                    try job.check()
                    guard self.activeID == tab.id else { return }
                    self.book = try result.get()
                } catch { self.report(error) }
            }
        }
    }

    func addBook(_ options: BookOptions) {
        guard let book, book.id == activeID, let source, task == nil, !batchActive else { return }
        self.book = nil
        let job = ScanRequest()
        request = job
        task = "Разделение разворота · \(engineName)…"
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: UInt8(jobs), job: job)
        let target = draft
        queue.async {
            let result = Result { try options.pages(source, processor: processor, draft: target) }
            DispatchQueue.main.async {
                self.request = nil
                self.task = nil
                do {
                    let pair = try result.get()
                    do { try job.check() } catch {
                        for page in pair { try? FileManager.default.removeItem(at: page.file) }
                        throw error
                    }
                    self.replacePages(self.pages + pair, selection: Set(pair.map(\.id)))
                    self.showPages = true
                    self.pdfNote = "Добавлен разворот · для PDF с поиском нажми ⇧⌘T"
                } catch { self.report(error) }
            }
        }
    }
}
