import Foundation
import CoreGraphics

@main
struct PDFTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var draft: PDFDraft? = PDFDraft(root: root)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var pages = [SheetPage]()
        for w in [210, 120, 150] {
            let ctx = CGContext(data: nil, width: w, height: 297, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            pages.append(try draft!.snapshot(Frame(image: ctx.makeImage()!, dpi: 72)))
        }
        pages.swapAt(0, 2)
        try PDFDraft.export(pages, to: url)
        let pdf = CGPDFDocument(url as CFURL)!
        precondition(pdf.numberOfPages == 3)
        for (i,w) in [150, 120, 210].enumerated() {
            precondition(pdf.page(at: i+1)!.getBoxRect(.mediaBox).width == CGFloat(w))
        }
        do { try PDFDraft.export(pages, to: url); fatalError("Overwrite") } catch {}
        print("PDF order, page sizes and overwrite guard OK")
        try draft!.checkpoint(pages, changed: true)
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        draft = nil
        let recovered = PDFDraft.recoverable(root: root)
        precondition(recovered.count == 1)
        let fm = FileManager.default
        let folder = pages[0].file.deletingLastPathComponent()
        let index = folder.appendingPathComponent("pages.json")
        let original = try Data(contentsOf: index)
        let hidden = folder.appendingPathComponent("unavailable")
        try fm.moveItem(at: pages[1].file, to: hidden)
        let partial = try? recovered[0].restore()
        precondition(partial == nil)
        let preserved = try Data(contentsOf: index)
        precondition(preserved == original)
        try fm.moveItem(at: hidden, to: pages[1].file)
        let restored = try recovered[0].restore()
        precondition(restored.map(\.id) == pages.map(\.id))
        precondition(restored.map { Int($0.size.width.rounded()) } == [150, 120, 210])
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        try recovered[0].checkpoint([restored[1]], changed: true)
        let remaining = try recovered[0].restore()
        precondition(remaining.count == 1)
        recovered[0].clean()
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        print("PDF recovery, lock, order and cleanup OK")

        draft = PDFDraft(root: root)
        let imported = try draft!.load([url])
        try draft!.checkpoint(imported, changed: true)
        draft = nil
        let source = imported[0].file
        let broken = source.deletingLastPathComponent().appendingPathComponent("pages.json")
        try Data("[".utf8).write(to: broken)
        try Data().write(to: source)
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        precondition(fm.fileExists(atPath: source.path) && fm.fileExists(atPath: broken.path))
        try Data(contentsOf: url).write(to: source)
        let salvaged = try PDFDraft.recoverable(root: root).first?.restore()
        precondition(salvaged?.count == pdf.numberOfPages)
        print("Partial recovery blocked, damaged index and unreadable PDF preserved OK")
    }
}
