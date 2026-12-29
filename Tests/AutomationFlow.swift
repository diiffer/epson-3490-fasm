import AppKit
import PDFKit

@main
struct AutomationFlow {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        if CommandLine.arguments.count == 2 {
            let ctx = CGContext(data:nil,width:1500,height:600,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(gray:1,alpha:1)
            ctx.fill(CGRect(x:0,y:0,width:1500,height:600))
            ctx.textPosition = CGPoint(x:80,y:410)
            let font = CTFontCreateWithName("Helvetica" as CFString,88,nil)
            let line = NSAttributedString(string:"ORANGE PLANET",attributes:[.font:font,.foregroundColor:NSColor.black])
            CTLineDraw(CTLineCreateWithAttributedString(line),ctx)
            let rep = NSBitmapImageRep(cgImage:ctx.makeImage()!)
            try rep.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("sheet.png"))
            return
        }
        let files = try FileManager.default.contentsOfDirectory(at:root.appendingPathComponent("out"),includingPropertiesForKeys:nil)
        let docs = files.filter { $0.lastPathComponent.hasPrefix("Документ") && $0.pathExtension == "png" }
        if CommandLine.arguments.last == "compare" {
            precondition(docs.count == 2)
            let bytes = try docs.map { try Data(contentsOf:$0) }
            precondition(bytes[0] == bytes[1])
            print("CLI native and FASM PNG match")
            return
        }
        precondition(files.count == 7 && docs.count == 1)
        let names = Set(files.map { $0.lastPathComponent.uppercased() })
        precondition(names.contains("ORANGE-PLANET.PNG") && names.contains("ORANGE-PLANET-2.PNG"))
        for file in files {
            if file.pathExtension == "pdf" {
                let doc = PDFDocument(url:file)!
                precondition(doc.pageCount == 1)
                if file.lastPathComponent.uppercased().hasPrefix("ORANGE") {
                    precondition(doc.string?.uppercased().contains("PLANET") == true)
                }
            } else {
                let data = try Data(contentsOf:file)
                precondition(NSBitmapImageRep(data:data)?.pixelsWide == 1500)
            }
        }
        print("Profiles, multiple formats, OCR filename, collisions and searchable PDF OK")
    }
}
