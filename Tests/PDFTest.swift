import Foundation
import CoreGraphics

@main
struct PDFTest {
    static func main() throws {
        let draft = PDFDraft()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var pages = [SheetPage]()
        for w in [210, 120, 150] {
            let ctx = CGContext(data: nil, width: w, height: 297, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            pages.append(try draft.snapshot(Frame(image: ctx.makeImage()!, dpi: 72)))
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
    }
}
