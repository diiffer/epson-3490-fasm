import PDFKit
import CoreText

@main
struct SearchablePDFTest {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let draft = PDFDraft(root: root)
        let bitmap = CGContext(data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        bitmap.setFillColor(red: 0, green: 0.6, blue: 1, alpha: 1)
        bitmap.fill(CGRect(x: 75, y: 195, width: 300, height: 50))
        let scan = Frame(image: bitmap.makeImage()!, dpi: 144)
        let sheet = try draft.snapshot(scan)
        let edited = try sheet.edited(turns: 1, crop: CGRect(x: 0.125, y: 0.125, width: 0.75, height: 0.75))

        let source = root.appendingPathComponent("source.pdf")
        var rect = CGRect(x: 0, y: 0, width: 180, height: 120)
        let ctx = CGContext(source as CFURL, mediaBox: &rect, nil)!
        ctx.beginPDFPage(nil)
        ctx.textPosition = CGPoint(x: 20, y: 60)
        let native = "Текст PDF"
        let line = NSAttributedString(string: native, attributes: [.font: NSFont.systemFont(ofSize: 16)])
        CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let original = try draft.load([source])[0]

        let first = OCRLine(text: "Проверка поиска", box: CGRect(x: 0.1, y: 0.8, width: 0.7, height: 0.05))
        let second = OCRLine(text: "Office test 123", box: CGRect(x: 0.2, y: 0.3, width: 0.5, height: 0.04))
        let third = OCRLine(text: "Поворот 90", box: CGRect(x: 0.15, y: 0.5, width: 0.55, height: 0.1))
        let pages = [
            OCRPage(source: .image(scan), lines: [first, second], existingText: nil),
            OCRPage(source: .page(edited), lines: [third], existingText: nil),
            OCRPage(source: .page(original), lines: [first], existingText: native)
        ]
        let output = root.appendingPathComponent("result.pdf")
        try SearchablePDF.export(pages, to: output)
        let pdf = PDFDocument(url: output)!
        precondition(pdf.pageCount == 3)
        precondition(pdf.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 300, height: 400))
        precondition(pdf.page(at: 1)!.bounds(for: .mediaBox).size == edited.size)
        precondition(pdf.page(at: 2)!.string == native)
        for (i, item) in [(0, first), (0, second), (1, third)] {
            let page = pdf.page(at: i)!
            let size = page.bounds(for: .mediaBox).size
            let expected = item.box.applying(CGAffineTransform(scaleX: size.width, y: size.height))
            let found = pdf.findString(item.text, withOptions: [])
            precondition(found.count == 1 && found[0].pages.first === page)
            let selection = found[0].bounds(for: page)
            precondition(expected.insetBy(dx: -1, dy: -1).contains(selection))
            precondition(selection.insetBy(dx: -1, dy: -1).contains(expected))
        }

        // Сравниваем пиксели после обычного экспорта и после добавления слоя поиска.
        let plain = root.appendingPathComponent("plain.pdf")
        try PDFDraft.export([sheet, edited, original], to: plain)
        let before = try draft.load([plain])
        let after = try draft.load([output])
        for i in pages.indices {
            let sourceRGB = try before[i].render(maxSide: 1200).rgb(ScanRequest())
            let outputRGB = try after[i].render(maxSide: 1200).rgb(ScanRequest())
            precondition(sourceRGB == outputRGB)
        }
        print("PDF search, selection, DPI, crop, rotation and original text OK")

        let cropped = try after[0].edited(crop: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        let turned = try cropped.edited(turns: 1)
        let repeated = (after + [cropped, turned]).map { page -> OCRPage in
            let source = OCRSource.page(page)
            return OCRPage(source: source, lines: [], existingText: source.embeddedText())
        }
        let again = root.appendingPathComponent("again.pdf")
        try SearchablePDF.export(repeated, to: again)
        let reopened = PDFDocument(url: again)!
        precondition(reopened.findString(native, withOptions: []).count == 1)
        precondition(reopened.findString(first.text, withOptions: []).count == 3)
        precondition(reopened.findString(second.text, withOptions: []).count == 1)
        precondition(reopened.page(at: 3)!.string == first.text)
        precondition(reopened.page(at: 4)!.string == first.text)
        let rotated = reopened.page(at: 4)!
        let start = reopened.findString("Проверка", withOptions: []).last!.bounds(for: rotated)
        let end = reopened.findString("поиска", withOptions: []).last!.bounds(for: rotated)
        precondition(start.midY > end.midY && abs(start.midX - end.midX) < 1)
        print("Repeated export and exclusion of cropped text OK")

        let bytes = try Data(contentsOf: output)
        do { try SearchablePDF.export(pages, to: output); fatalError("Overwrite") } catch is Failure {}
        let unchanged = try Data(contentsOf: output)
        precondition(bytes == unchanged)
        let files = Set(try fm.contentsOfDirectory(atPath: root.path))
        var calls = 0
        do {
            try SearchablePDF.export(pages, to: root.appendingPathComponent("cancelled.pdf")) {
                calls += 1
                if calls == 4 { throw CancellationError() }
            }
            fatalError("Cancellation ignored")
        } catch is CancellationError {}
        let remaining = Set(try fm.contentsOfDirectory(atPath: root.path))
        precondition(remaining == files)
        print("Searchable PDF overwrite guard, cancellation and cleanup OK")
    }
}
