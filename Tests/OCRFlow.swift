import PDFKit
import CoreText

@main
struct OCRFlow {
    static func sheet(_ lines: [String]) -> Frame {
        let ctx = CGContext(data: nil, width: 1800, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1800, height: 900))
        let font = CTFontCreateWithName("Helvetica" as CFString, 78, nil)
        for (i, text) in lines.enumerated() {
            ctx.textPosition = CGPoint(x: 80, y: 745 - i*150)
            let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
            CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        }
        return Frame(image: ctx.makeImage()!, dpi: 150)
    }

    static func checkPDF(_ url: URL) {
        let pdf = PDFDocument(url: url)!
        precondition(pdf.pageCount == 3)
        let first = pdf.page(at: 0)!
        let box = first.bounds(for: .mediaBox)
        precondition(abs(box.width - 864) < 1 && abs(box.height - 432) < 1)
        // Верхняя и нижняя строки должны искаться на своих местах и только один раз.
        for (word, index) in [("Проверка", 0), ("scanner", 0), ("processing", 2)] {
            let hits = pdf.findString(word, withOptions: .caseInsensitive)
            precondition(hits.count == 1 && hits[0].pages.first === pdf.page(at: index), word)
            if index == 0 {
                let y = hits[0].bounds(for: first).midY
                precondition(word == "Проверка" ? y > box.midY : y < box.midY)
            }
        }
        let blank = pdf.page(at: 1)?.string ?? ""
        precondition(blank.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    static func main() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let draft = PDFDraft(root: dir)
        defer { draft.clean() }
        let build = ProcessInfo.processInfo.environment["SCANLINE_BUILD_DIR"]
        let binary = build.map { $0 + "/Scanline.app/Contents/Resources/server" } ?? "build/server"
        let useFASM = CommandLine.arguments.contains("--fasm")
        let backend = useFASM ? Backend(binary: URL(fileURLWithPath: binary)) : nil
        defer { backend?.stop() }

        let image = sheet(["Проверка распознавания текста", "Сканирование документов",
                           "Русский English 12345", "Scanline document scanner"])
        let blank = try draft.snapshot(sheet([]))
        let last = try draft.snapshot(sheet(["Printed image processing"]))
        let input = dir.appendingPathComponent("input.pdf")
        try PDFDraft.export([last], to: input)
        let raster = try draft.load([input])
        let sources: [OCRSource] = [.image(image), .page(blank), .page(raster[0])]
        let cancelled = ScanRequest()
        cancelled.cancel()
        do {
            _ = try OCR.recognize(sources, language: .both, backend: backend, jobs: 4, job: cancelled)
            fatalError("Cancelled request started")
        } catch is CancellationError {}

        var progress = [Int]()
        let pages = try OCR.recognize(sources, language: .both, backend: backend, jobs: 4, job: ScanRequest()) {
            progress.append($0)
        }
        precondition(progress == [1, 2, 3])
        precondition(pages.count == 3 && pages.allSatisfy { $0.existingText == nil })
        precondition(pages[0].text.lowercased().contains("проверка") && pages[0].text.lowercased().contains("scanner"))
        precondition(pages[1].lines.isEmpty && pages[1].text.isEmpty)
        precondition(pages[2].text.lowercased().contains("processing"))
        if useFASM { precondition(backend?.running == true) }
        print("Russian, English, blank page and raster PDF OK", useFASM ? "with FASM" : "with Vision")

        let txt = dir.appendingPathComponent("result.txt")
        let pdf = dir.appendingPathComponent("result.pdf")
        try OCR.saveText(pages, to: txt)
        let text = try String(contentsOf: txt, encoding: .utf8)
        precondition(text.components(separatedBy: "\n\u{c}\n") == pages.map(\.text))
        try SearchablePDF.export(pages, to: pdf)
        checkPDF(pdf)
        let original = try [txt, pdf].map { try Data(contentsOf: $0) }
        do { try OCR.saveText([pages[2]], to: txt); fatalError("TXT overwrite") } catch is Failure {}
        do { try SearchablePDF.export([pages[2]], to: pdf); fatalError("PDF overwrite") } catch is Failure {}
        let after = try [txt, pdf].map { try Data(contentsOf: $0) }
        precondition(original == after)
        print("UTF-8, PDF search, page geometry and overwrite guards OK")

        let imported = try draft.load([pdf])
        let crop = try imported[0].edited(crop: CGRect(x: 0, y: 0, width: 1, height: 0.3))
        let top = OCRSource.page(crop).embeddedText()?.lowercased() ?? ""
        precondition(top.contains("проверка") && !top.contains("scanner"))
        let again = try OCR.recognize(imported.map { .page($0) }, language: .both,
                                      backend: backend, jobs: 4, job: ScanRequest())
        precondition(again.count == 3 && again[0].existingText != nil && again[2].existingText != nil)
        precondition(again[0].lines.isEmpty && again[2].lines.isEmpty)
        let copy = dir.appendingPathComponent("copy.pdf")
        try SearchablePDF.export(again, to: copy)
        checkPDF(copy)
        let files = try fm.contentsOfDirectory(atPath: dir.path).sorted()
        var calls = 0
        do {
            try OCR.saveText(pages, to: dir.appendingPathComponent("cancelled.txt")) {
                calls += 1
                if calls == 2 { throw CancellationError() }
            }
            fatalError("Cancelled TXT saved")
        } catch is CancellationError {}
        let remaining = try fm.contentsOfDirectory(atPath: dir.path).sorted()
        precondition(files == remaining)
        print("Existing text reused without duplicates, OCR and export cancellation OK")
    }
}
