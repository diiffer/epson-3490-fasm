import AppKit
import PDFKit
import CoreText
import Vision

@main
struct EditionFlow {
    static func sample(_ url: URL) {
        var box = CGRect(x: 0, y: 0, width: 280, height: 360)
        let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
        for word in ["ALPHA","BRAVO"] {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: 0, green: 0.6, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 20,y: 40,width: 240,height: 100))
            ctx.textPosition = CGPoint(x: 28,y: 250)
            let line = NSAttributedString(string: word, attributes: [.font: NSFont.systemFont(ofSize: 24),
                                                                     .foregroundColor: NSColor.black])
            CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    static func checkRaster(_ doc: CGPDFDocument) throws {
        for i in 1...doc.numberOfPages {
            let p = doc.page(at: i)!
            var resources: CGPDFDictionaryRef?
            precondition(CGPDFDictionaryGetDictionary(p.dictionary!, "Resources", &resources))
            var fonts: CGPDFDictionaryRef?
            precondition(!CGPDFDictionaryGetDictionary(resources!, "Font", &fonts))
            var objects: CGPDFDictionaryRef?
            precondition(CGPDFDictionaryGetDictionary(resources!, "XObject", &objects))
            precondition(CGPDFDictionaryGetCount(objects!) == 1)
            CGPDFDictionaryApplyFunction(objects!, { _, value, _ in
                var stream: CGPDFStreamRef?
                precondition(CGPDFObjectGetValue(value, .stream, &stream))
                let dict = CGPDFStreamGetDictionary(stream!)!
                var subtype: UnsafePointer<CChar>?
                precondition(CGPDFDictionaryGetName(dict,"Subtype",&subtype))
                precondition(String(cString: subtype!) == "Image")
            }, nil)
        }
    }

    static func readImage(_ url: URL) throws -> String {
        let pdf = CGPDFDocument(url as CFURL)!
        let ctx = CGContext(data: nil, width: 840, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0,y: 0,width: 840,height: 1080))
        ctx.scaleBy(x: 3,y: 3)
        ctx.drawPDFPage(pdf.page(at: 1)!)
        let reader = VNRecognizeTextRequest()
        reader.recognitionLanguages = ["en-US"]
        reader.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: ctx.makeImage()!, orientation: .up).perform([reader])
        return (reader.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
            .uppercased().filter { $0.isLetter }
    }

    static func markers(_ dir: URL, draft: PDFDraft) throws {
        for (name,secret) in [("a","RAVENAPPLE"),("b","LEMONMAPLE")] {
            let url = dir.appendingPathComponent("source-"+name+".pdf")
            var box = CGRect(x: 0,y: 0,width: 280,height: 360)
            let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
            ctx.beginPDFPage(nil)
            for (text,y) in [(secret,250),("VISIBLEPEAR",120)] {
                ctx.textPosition = CGPoint(x: 32,y: y)
                let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 24),
                                                                          .foregroundColor: NSColor.black])
                CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
            }
            ctx.endPDFPage()
            ctx.closePDF()
            let original = try readImage(url)
            precondition(original.contains(secret) && original.contains("VISIBLEPEAR"), original)
            let copy = try PDFEdition(draft.load([url]))
            precondition(copy.document.findString(secret, withOptions: []).count == 1)
            try copy.mask(0, rect: CGRect(x: 20,y: 235,width: 235,height: 50))
            let clean = dir.appendingPathComponent("removed-"+name+".pdf")
            try copy.export(clean)
            let doc = PDFDocument(url: clean)!
            precondition(doc.findString(secret, withOptions: []).isEmpty)
            let after = try readImage(clean)
            precondition(!after.contains(secret) && after.contains("VISIBLEPEAR"), after)
        }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        check.arguments = ["Tests/pdf_objects.py",dir.path]
        try check.run()
        check.waitUntilExit()
        precondition(check.terminationStatus == 0)
        print("Vision reads both original markers and only the control after erasure OK")
    }

    static func main() throws {
        setbuf(stdout, nil)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let draft = PDFDraft(root: dir)
        defer { draft.clean(); try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("two.pdf")
        sample(source)
        let original = try Data(contentsOf: source)
        let pages = try draft.load([source])
        let copy = try PDFEdition(pages)
        let doc = copy.document
        precondition(doc.pageCount == 2 && doc.findString("bravo",withOptions: .caseInsensitive).count == 1)
        try copy.note(0, at: CGPoint(x: 30,y: 175), text: "NOTE")
        try copy.bookmark(1, title: "SECOND")
        try copy.signature(1, points: [CGPoint(x: 40,y: 30),CGPoint(x: 55,y: 25),CGPoint(x: 92,y: 31)])
        try copy.stamp(start: 12)
        try copy.stamp(watermark: "DRAFT")
        let plain = dir.appendingPathComponent("marked.pdf")
        try copy.export(plain)
        let marked = PDFDocument(url: plain)!
        precondition(marked.outlineRoot?.child(at: 0)?.destination?.page === marked.page(at: 1))
        precondition(marked.page(at: 0)!.annotations.compactMap(\.userName).allSatisfy { $0 == "Scanline" })
        precondition(marked.outlineRoot?.numberOfChildren == 1)
        precondition(marked.pageCount == 2 && marked.outlineRoot?.child(at: 0)?.label == "SECOND")
        precondition(marked.page(at: 0)!.annotations.contains { $0.contents == "NOTE" })
        precondition(marked.page(at: 1)!.annotations.contains { $0.type == "Ink" })
        precondition(marked.page(at: 1)!.annotations.contains { $0.contents == "13" })
        precondition(marked.page(at: 0)!.annotations.contains { $0.contents == "DRAFT" })
        precondition(marked.findString("ALPHA",withOptions: []).count == 1)
        print("PDF search, annotation, ink, bookmark, watermark and numbering OK")
        copy.revert()
        let box = CGRect(x: 20,y: 235,width: 150,height: 50)
        try copy.mask(0, rect: box)
        copy.revert()
        precondition(!copy.redacting)
        try copy.mask(0, rect: box)
        try copy.mask(0, rect: CGRect(x: 70,y: 60,width: 60,height: 60))
        let out = dir.appendingPathComponent("clean.pdf")
        do { try copy.export(out) { throw CancellationError() }; fatalError("Cancel") } catch is CancellationError {}
        precondition(!FileManager.default.fileExists(atPath: out.path))
        try copy.export(out)
        let cleaned = PDFDocument(url: out)!
        precondition(cleaned.pageCount == 2 && cleaned.outlineRoot == nil)
        precondition(cleaned.findString("ALPHA",withOptions: []).isEmpty)
        let quartz = CGPDFDocument(out as CFURL)!
        try checkRaster(quartz)
        let image = CGContext(data: nil, width: 280, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        image.drawPDFPage(quartz.page(at: 1)!)
        let rgb = try Frame(image: image.makeImage()!, dpi: 72).rgb(ScanRequest())
        for y in 239...280 {
            for x in 24...165 {
                let i = ((359-y)*280+x)*3
                precondition(rgb[i] < 5 && rgb[i+1] < 5 && rgb[i+2] < 5)
            }
        }
        precondition(rgb[(269*280+90)*3+2] < 5 && rgb[(269*280+200)*3+2] > 230)
        let after = try Data(contentsOf: source)
        precondition(original == after)
        do { try copy.export(out); fatalError("Overwrite") } catch is Failure {}
        let crop = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let rotated = try PDFEdition([pages[1].edited(turns: 1, crop: crop)])
        let rect = CGRect(x: 20, y: 40, width: 80, height: 90)
        try rotated.mask(0, rect: rect)
        let other = dir.appendingPathComponent("rotated.pdf")
        var calls = 0
        do {
            try rotated.export(other) {
                calls += 1
                if calls == 3 { throw CancellationError() }
            }
            fatalError("Cancel during render")
        } catch is CancellationError {}
        precondition(!FileManager.default.fileExists(atPath: other.path))
        try rotated.export(other)
        let single = CGPDFDocument(other as CFURL)!
        try checkRaster(single)
        let first = single.page(at: 1)!
        let size = first.getBoxRect(.mediaBox)
        precondition(size.width == 288 && size.height == 224)
        let rotatedContext = CGContext(data: nil, width: 288, height: 224, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        rotatedContext.drawPDFPage(first)
        let data = try Frame(image: rotatedContext.makeImage()!, dpi: 72).rgb(ScanRequest())
        precondition(data[(143*288+60)*3+2] < 5)
        try markers(dir,draft: draft)
        print("Pixel erasure, raster-only objects, rotated crop, undo, original, cancellation and overwrite guard OK")
    }
}
