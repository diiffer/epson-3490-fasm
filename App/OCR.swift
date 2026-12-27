import Foundation
import PDFKit
import Vision

enum OCRLanguage: String, CaseIterable {
    case both = "Русский + English"
    case russian = "Русский"
    case english = "English"

    var codes: [String] {
        switch self {
        case .both: return ["ru-RU", "en-US"]
        case .russian: return ["ru-RU"]
        case .english: return ["en-US"]
        }
    }
}

struct OCRLine {
    let text: String
    let box: CGRect
}

struct OCRPage {
    let source: OCRSource
    let lines: [OCRLine]
    let existingText: String?

    var text: String { existingText ?? lines.map(\.text).joined(separator: "\n") }
}

enum OCRSource {
    case image(Frame)
    case page(SheetPage)

    // Уменьшаем только рабочую копию. В экспорт попадёт исходное изображение.
    func raster() throws -> Frame {
        let limit: CGFloat = 4096
        switch self {
        case .image(let frame):
            if CGFloat(max(frame.w, frame.h)) <= limit { return frame }
            return try Edits().apply(to: frame, maxSide: limit)
        case .page(let sheet):
            let side = max(sheet.size.width, sheet.size.height) * 300 / 72
            return try sheet.render(maxSide: min(limit, max(1200, side)))
        }
    }

    // Из PDF берём текст только в пределах видимой области страницы.
    func embeddedSelection() -> (PDFPage, PDFSelection, CGAffineTransform)? {
        guard case .page(let sheet) = self, sheet.record.number > 0,
              let doc = PDFDocument(url: sheet.file), let page = doc.page(at: sheet.record.number - 1),
              page.numberOfCharacters > 0, let ref = page.pageRef else { return nil }
        let crop = sheet.record.crop
        let bounds = ref.getBoxRect(.cropBox).intersection(ref.getBoxRect(.mediaBox))
        var size = bounds.size
        if ref.rotationAngle % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        var transform = ref.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                               rotate: 0, preserveAspectRatio: true)
        transform = transform.concatenating(CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height))
        for _ in 0..<sheet.record.turns {
            transform = transform.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1))
        }
        transform = transform.concatenating(CGAffineTransform(translationX: -crop.minX, y: crop.maxY - 1))
            .concatenating(CGAffineTransform(scaleX: 1 / crop.width, y: 1 / crop.height))
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform.inverted()).intersection(bounds)
        guard let selection = page.selection(for: rect) else { return nil }
        return (page, selection, transform)
    }

    func embeddedText() -> String? {
        let text = embeddedSelection()?.1.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

enum OCR {
    static func recognize(_ sources: [OCRSource], language: OCRLanguage, backend: Backend?,
                          jobs: UInt8, job: ScanRequest, progress: (Int) -> Void = { _ in }) throws -> [OCRPage] {
        try job.check()
        guard !sources.isEmpty else { throw Failure("Выбери снимок или страницы PDF") }
        var pages = [OCRPage]()
        for source in sources {
            try job.check()
            let page = try autoreleasepool { () throws -> OCRPage in
                if let text = source.embeddedText() {
                    return OCRPage(source: source, lines: [], existingText: text)
                }
                var frame = try source.raster()
                try job.check()
                if let backend {
                    let session = try backend.start(job)
                    let data = try job.process(frame.rgb(job), width: frame.w, height: frame.h, jobs: jobs,
                                               threshold: nil, median: false, session: session, ocr: true)
                    frame = try frame.grayscale(data)
                }
                let lines = try read(frame.image, language: language, job: job)
                return OCRPage(source: source, lines: lines, existingText: nil)
            }
            pages.append(page)
            progress(pages.count)
        }
        try job.check()
        return pages
    }

    private static func read(_ image: CGImage, language: OCRLanguage, job: ScanRequest) throws -> [OCRLine] {
        try job.check()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let available = try request.supportedRecognitionLanguages()
        guard language.codes.allSatisfy(available.contains) else {
            throw Failure("Выбранный язык недоступен в Vision на этом Mac. Выбери другой язык.")
        }
        request.recognitionLanguages = language.codes
        request.usesLanguageCorrection = true
        try job.withCancellation({ request.cancel() }) {
            try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        }
        return (request.results ?? []).compactMap { observation in
            guard let match = observation.topCandidates(1).first else { return nil }
            let text = match.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let box = observation.boundingBox.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !text.isEmpty, !box.isEmpty else { return nil }
            return OCRLine(text: text, box: box)
        }
    }

    static func text(_ pages: [OCRPage]) -> String {
        pages.map(\.text).joined(separator: "\n\u{c}\n")
    }

    static func saveText(_ pages: [OCRPage], to url: URL, check: () throws -> Void = {}) throws {
        guard !pages.isEmpty, url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("Выбери новое имя для текста")
        }
        try check()
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).txt")
        try Data(text(pages).utf8).write(to: tmp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try check()
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
