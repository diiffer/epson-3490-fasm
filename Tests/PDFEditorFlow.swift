import PDFKit
import CoreText

@main
struct PDFEditorFlow {
    static func main() throws {
        setbuf(stdout, nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        func make(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name + ".pdf")
            var rect = CGRect(x: 0, y: 0, width: 240, height: 320)
            let ctx = CGContext(url as CFURL, mediaBox: &rect, nil)!
            for i in 1...2 {
                ctx.beginPDFPage(nil)
                ctx.textPosition = CGPoint(x: 40, y: 180)
                let line = NSAttributedString(string: "\(name)\(i) Пример", attributes: [.font: NSFont.systemFont(ofSize: 16)])
                CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
                ctx.setFillColor(red: 0, green: 0.6, blue: 1, alpha: 1)
                ctx.fill(CGRect(x: 50, y: 80, width: 140, height: 40))
                ctx.endPDFPage()
            }
            ctx.closePDF()
            return url
        }
        // Минимальный PDF с закладкой, ведущей на второй лист.
        func bookmarked() throws -> URL {
            let objects = [
                "<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>",
                "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 120 160] >>",
                "<< /Type /Page /Parent 2 0 R /Contents [] >>", "<< /Type /Page /Parent 2 0 R /Contents [] >>",
                "<< /Type /Outlines /First 6 0 R /Last 6 0 R /Count 1 >>",
                "<< /Title (Second) /Parent 5 0 R /Dest [4 0 R /Fit] >>"
            ]
            var body = "%PDF-1.4\n"
            var table = "xref\n0 7\n0000000000 65535 f \n"
            for (i, object) in objects.enumerated() {
                table += String(format: "%010d 00000 n \n", body.utf8.count)
                body += "\(i+1) 0 obj\n\(object)\nendobj\n"
            }
            let start = body.utf8.count
            body += table + "trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
            let url = root.appendingPathComponent("marks.pdf")
            try Data(body.utf8).write(to: url)
            return url
        }
        let a = try make("A"), b = try make("B")
        let bytes = try [a,b].map { try Data(contentsOf: $0) }
        var draft: PDFDraft? = PDFDraft(root: root)
        let front = try draft!.load([a])
        let back = try draft!.load([b])
        let image = CGContext(data: nil, width: 80, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let scan = try draft!.snapshot(Frame(image: image.makeImage()!, dpi: 72))
        var pages = PDFTools.interleave(front, back, reverse: true) + [scan]
        pages[0] = try pages[0].edited(crop: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        pages[1] = try pages[1].edited(turns: 1)
        let file = root.appendingPathComponent("result.pdf")
        try PDFDraft.export(pages, to: file, compress: true)
        let pdf = PDFDocument(url: file)!
        precondition(pdf.pageCount == 5)
        for (i, token) in ["A1","B2","A2","B1"].enumerated() {
            let text = pdf.page(at: i)?.string ?? ""
            precondition(text.contains(token) && text.contains("Пример"))
        }
        precondition(pdf.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 192, height: 256))
        precondition(pdf.page(at: 1)!.bounds(for: .mediaBox).size == CGSize(width: 320, height: 240))
        // Проверяем поворот и обрезку несимметричной части листа.
        let strip = try front[0].edited(crop: CGRect(x: 0.25, y: 0.65, width: 0.4, height: 0.06))
        let rotated = try strip.edited(turns: 1)
        let sample = try rotated.render(maxSide: 128)
        let pixels = try sample.rgb(ScanRequest())
        let center = ((sample.h / 2) * sample.w + sample.w / 2) * 3
        precondition(pixels[center] < 20 && pixels[center+2] > 230)
        let ranges = try PDFTools.split(pages, mode: .ranges, value: "1-2, 4,5")
        let chunks = try PDFTools.split(pages, mode: .interval, value: "2")
        let marks = try PDFTools.split(draft!.load([bookmarked()]), mode: .bookmarks, value: "")
        let sized = try PDFTools.split(pages, mode: .size, value: "1")
        precondition(marks.count == 2 && sized.count == 1 && chunks.map(\.count) == [2,2,1])
        for bad in ["0","-1","1-6","3-2","1,"] {
            do { _ = try PDFTools.split(pages, mode: .ranges, value: bad); fatalError() } catch is Failure {}
        }
        let parts = root.appendingPathComponent("parts")
        try PDFTools.batch(ranges, at: parts)
        do { try PDFTools.batch(ranges, at: parts); fatalError("Overwrite") } catch is Failure {}
        let part = PDFDocument(url: parts.appendingPathComponent("001.pdf"))!
        precondition(part.pageCount == 2 && part.page(at: 1)!.string!.contains("B2"))
        for ext in ["jpg","png"] {
            let dir = root.appendingPathComponent(ext)
            try PDFTools.batch([[pages[0]]], at: dir, format: ext)
            let frame = try Frame.load(dir.appendingPathComponent("001." + ext))
            precondition(frame.w == 800)
        }
        // Шумный снимок позволяет проверить реальное уменьшение файла.
        let noisy = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        var seed: UInt32 = 123
        for i in 0..<(512*512) {
            seed = seed &* 1664525 &+ 1013904223
            noisy.data!.storeBytes(of: seed, toByteOffset: i*4, as: UInt32.self)
        }
        let photo = try draft!.snapshot(Frame(image: noisy.makeImage()!, dpi: 150))
        let large = root.appendingPathComponent("large.pdf")
        let small = root.appendingPathComponent("small.pdf")
        try PDFDraft.export([photo], to: large)
        try PDFDraft.export([photo], to: small, compress: true)
        let sizes = try [large, small].map { try Data(contentsOf: $0).count }
        print("Scan compression", sizes)
        precondition(sizes[1] < sizes[0])
        let duplicate = try pages[0].edited()
        try draft!.checkpoint(pages + [duplicate], changed: true)
        draft = nil
        let restored = PDFDraft.recoverable(root: root).first!
        let recovered = try restored.restore()
        precondition(recovered.map(\.id) == (pages + [duplicate]).map(\.id))
        precondition(recovered.map(\.size) == (pages + [duplicate]).map(\.size))
        let after = try [a,b].map { try Data(contentsOf: $0) }
        precondition(bytes == after)
        print("PDF editor OK")
    }
}
