import AppKit
import CoreText

@main
struct SmartFlow {
    static func text() -> Frame {
        let c = CGContext(data: nil, width: 1100, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 1100, height: 600))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        for (i,s) in ["Scanline document processing", "Local scanner application",
                      "Automatic orientation of the page", "Проверка направления текста"].enumerated() {
            c.textPosition = CGPoint(x: 70, y: 500-i*110)
            let line = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
            CTLineDraw(CTLineCreateWithAttributedString(line), c)
        }
        return Frame(image: c.makeImage()!, dpi: 300)
    }

    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let offline = CommandLine.arguments.contains("--offline")
        let model = Workspace(defaults: defaults, offline: offline)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        func wait() {
            let end = Date().addingTimeInterval(30)
            while model.task != nil && Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(model.task == nil && model.error == nil, model.error ?? "Timeout")
        }
        let job = ScanRequest()
        let processor = ImageProcessor(backend: offline ? nil : model.backend, jobs: 8, job: job)
        let w = 160, h = 120
        func index(_ x: Int, _ y: Int) -> Int { (w*y+x)*3 }
        var rgb = Data(repeating: 255, count: w*h*3)
        func set(_ x: Int, _ y: Int, _ v: UInt8) {
            let i = index(x,y)
            for k in i...i+2 { rgb[k] = v }
        }
        for y in 0..<h {
            for x in 0..<4 { set(x,y,10) }
            for x in 140..<w { set(x,y,0) }
        }
        for y in 40..<60 {
            for x in 20..<80 { set(x,y,205) }
            for x in 90..<115 { rgb[index(x,y)] = 32 }
        }
        for x in 20..<80 { set(x,80,209) }
        set(26,30,0)
        set(30,30,0)
        set(31,30,0)
        let frame = try Frame.fromRGB(rgb, width: w, height: h, dpi: 300)
        let output = try processor.tidy(frame, batch: true)
        let result = try output.rgb(job)
        precondition(output.dpi == frame.dpi && result[index(2,50)] == 255 && result[index(155,50)] == 0)
        precondition(result[index(26,30)] == 255 && result[index(30,30)] == 0)
        precondition(result[index(35,50)] == 217 && result[index(35,80)] == 209)
        precondition(result[index(97,50)] == 32 && result[index(97,50)+1] == 255)
        model.openPhoto(URL(fileURLWithPath: "copy.png"), frame: frame)
        model.openPhoto(URL(fileURLWithPath: "page.png"), frame: frame)
        model.reviewPage()
        wait()
        precondition(model.review?.kind == "Цветной лист" && model.review?.duplicates == ["copy.png"])
        model.review = nil
        model.filter = .smart
        model.process()
        wait()
        let comparison = try model.output?.rgb(job)
        let source = try model.source?.rgb(job)
        precondition(model.display == .compare && comparison == result && source == rgb && model.tabs.count == 2)
        print("Smart RGB, thin strokes, margins, dust, bleed, duplicates and compare OK")
        if offline {
            let page = text()
            for turns in 0...3 {
                let rotated = try Edits(turns: turns).apply(to: page)
                let tab = ScanTab(url: URL(fileURLWithPath: "text.png"), frame: rotated)
                let review = try PageReview.inspect(tab, tabs: model.tabs, job: job)
                precondition(review.turns == (4-turns)%4 && !review.soft && review.duplicates.isEmpty,
                             "Orientation \(turns) got \(String(describing: review.turns))")
            }
            for y in 0..<h {
                for x in 0..<w { set(x,y,UInt8(195+abs(x%12-6)*10)) }
            }
            let soft = try Frame.fromRGB(rgb, width: w, height: h, dpi: 300)
            let tab = ScanTab(url: URL(fileURLWithPath: "soft.png"), frame: soft)
            let review = try PageReview.inspect(tab, tabs: model.tabs, job: job)
            precondition(review.soft && review.turns == nil && review.duplicates.isEmpty)
            print("Four orientations, low sharpness and unrelated tabs OK")
        }
        job.cancel()
        do { _ = try processor.tidy(frame, batch: false); fatalError("Cancel") }
        catch is CancellationError {}
    }
}
