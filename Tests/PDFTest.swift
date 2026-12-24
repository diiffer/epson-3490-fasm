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
        let restored = recovered[0].restore()
        precondition(restored.map(\.id) == pages.map(\.id))
        precondition(restored.map { Int($0.size.width.rounded()) } == [150, 120, 210])
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        try recovered[0].checkpoint([restored[1]], changed: true)
        precondition(recovered[0].restore().count == 1)
        recovered[0].clean()
        precondition(PDFDraft.recoverable(root: root).isEmpty)
        print("PDF recovery, lock, order and cleanup OK")
    }
}
