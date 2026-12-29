import AppKit
import PDFKit
import CoreText

@main
struct BookFlow {
    static func fixture() -> Frame {
        let c = CGContext(data: nil, width: 1400, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 1400, height: 900))
        c.setFillColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)
        c.fill(CGRect(x: 616, y: 0, width: 48, height: 900))
        c.setFillColor(gray: 0, alpha: 1)
        c.fill(CGRect(x: 624, y: 320, width: 3, height: 65))
        c.fill(CGRect(x: 653, y: 320, width: 3, height: 65))
        let font = CTFontCreateWithName("Helvetica" as CFString, 42, nil)
        for (x,word) in [(52,"Chapter ALPHA"), (712,"Chapter BRAVO")] {
            for (i,s) in [word,"Printed book", "Page recognition","Document text"].enumerated() {
                c.textPosition = CGPoint(x: x, y: 760-i*125)
                let line = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
                CTLineDraw(CTLineCreateWithAttributedString(line), c)
            }
        }
        return Frame(image: c.makeImage()!, dpi: 150)
    }

    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let offline = CommandLine.arguments.contains("--offline")
        let m = Workspace(defaults: defaults, offline: offline)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { m.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        func wait() {
            let end = Date().addingTimeInterval(60)
            while m.task != nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(m.task == nil && m.error == nil, m.error ?? "Timeout")
        }
        let job = ScanRequest()
        let processor = ImageProcessor(backend: offline ? nil : m.backend, jobs: 4, job: job)
        let frame = fixture()
        m.openPhoto(dir.appendingPathComponent("spread.png"), frame: frame)
        m.findBook()
        wait()
        let spread = m.book!
        let cut = Int((spread.fraction*1400).rounded())
        print("Fold", cut, spread.detected)
        precondition(spread.detected && abs(cut-640) <= 2)
        m.addBook(BookOptions(fraction: spread.fraction, straighten: false))
        wait()
        precondition(m.pages.count == 2 && m.showPages && m.selected.count == 2)
        let a = try m.pages[0].read(), b = try m.pages[1].read()
        precondition(a.w == cut && b.w == 1400-cut && a.h == 900 && b.h == 900)
        let left = try a.rgb(job), right = try b.rgb(job)
        precondition(left[(540*a.w+625)*3] < 30 && right[(540*b.w+654-cut)*3] < 30)
        precondition(left[(540*a.w+cut-2)*3] > 220 && right[(540*b.w+2)*3] > 220)
        m.undoPDF()
        precondition(m.pages.isEmpty)
        m.undoPDF(redo: true)
        precondition(m.pages.count == 2)
        print("Split order, shadow reduction, gutter marks and undo OK")
        let reverse = BookOptions(fraction: spread.fraction, reversed: true, numbered: true, start: 17)
        let numbered = try reverse.pages(frame, processor: processor, draft: m.draft)
        let r = try numbered[0].read(), l = try numbered[1].read()
        precondition(r.w > l.w && r.h > 900 && l.h > 900)
        let bottom = try r.rgb(job).suffix(r.w*3*30)
        precondition(bottom.contains { $0 < 100 })
        let text = try OCR.recognize(numbered.map(OCRSource.page), language: .english,
                                     backend: processor.backend, jobs: 4, job: job)
        let file = dir.appendingPathComponent("search.pdf")
        try SearchablePDF.export(text, to: file)
        let pdf = PDFDocument(url: file)!
        precondition(pdf.pageCount == 2)
        for (i,word) in ["BRAVO","ALPHA"].enumerated() {
            let matches = pdf.findString(word, withOptions: .caseInsensitive)
            precondition(matches.count == 1 && matches[0].pages.first === pdf.page(at:i), word)
        }
        let plain = try BookOptions(fraction: 0.5, shadow: false, straighten: false)
            .pages(frame, processor: processor, draft: m.draft)
        let repaired = try plain[0].read()
        precondition(repaired.w == 700 && repaired.h == 900)
        let gray = try frame.grayscale(Data(repeating: 230, count: frame.w*frame.h))
        let fallback = try BookSpread.find(ScanTab(url: file, frame: gray), processor: processor)
        precondition(!fallback.detected && fallback.fraction == 0.5)
        var lines = Data(repeating: 255, count: 800*420)
        for column in 0..<800 {
            let x = column%400
            guard (15..<385).contains(x) else { continue }
            let shift = (column < 400 ? x : 400-x)/16
            for line in stride(from: 30, to: 380, by: 31) {
                for y in line+shift..<line+shift+3 { lines[y*800+column] = 0 }
            }
        }
        let base = try Frame.fromRGB(Data(repeating: 255, count: 800*420*3), width: 800, height: 420, dpi: 300)
        let tilted = try base.grayscale(lines)
        let straight = try BookOptions(shadow: false).pages(tilted, processor: processor, draft: m.draft)
        for page in straight {
            let aligned = try page.read()
            let angle = try processor.analyze(aligned, mode: .deskew)[0]
            precondition(aligned.w > 400 && aligned.h > 420 && abs(angle) <= 2, "Deskew residual \(angle)")
        }
        print("Independent deskew for opposite slopes OK")
        job.cancel()
        do { _ = try reverse.pages(frame, processor: processor, draft: m.draft); fatalError("Cancel") }
        catch is CancellationError {}
        print("Reverse order, numbering, searchable PDF, manual split, fallback and cancel OK")
    }
}
