import SwiftUI
import PDFKit

@main
struct BatchFlow {
    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        let offline = CommandLine.arguments.contains("--offline")
        let model = Workspace(defaults: defaults, offline: offline)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: dir)
        }
        model.folder = dir
        model.chainMode = true
        model.setChain([.median, .clean, .binary])
        model.jobs = 4
        func wait(_ ready: () -> Bool) {
            let end = Date().addingTimeInterval(270)
            while !ready() && Date() < end && model.error == nil {
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            precondition(model.error == nil && ready(), model.error ?? "Timeout")
        }
        func idle() { wait { model.task == nil && !model.batchActive } }

        if CommandLine.arguments.contains("--test-sheet") {
            let scanner = Scanner()
            defer { scanner.shutdown() }
            wait { scanner.connected }
            model.paper = .a4
            model.dpi = 300
            model.series = true
            model.batchOptions.skipBlank = false
            for i in 1...2 {
                print("A4", i)
                model.capture(scanner, overviewOnly: false, button: .start)
                wait { !scanner.active && model.task == nil && !model.batchActive }
                precondition(model.batch.count == i && model.batch.last?.status == .done)
                let page = try model.pages[i-1].read()
                precondition(abs(page.w - 2480) <= 1 && abs(page.h - 3508) <= 1)
                print("Processed", page.w, page.h)
                RunLoop.main.run(until: Date().addingTimeInterval(2))
            }
            let pdf = dir.appendingPathComponent("series.pdf")
            try PDFDraft.export(model.pages, to: pdf)
            precondition(PDFDocument(url: pdf)?.pageCount == 2 && model.tabs.isEmpty)
            print("Two physical A4 scans to PDF OK")
            return
        }

        func fixture(_ n: Int, blank: Bool = false) throws -> URL {
            let url = dir.appendingPathComponent("page\(n).png")
            let ctx = CGContext(data: nil, width: 200+n, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 200+n, height: 300))
            if !blank {
                ctx.setFillColor(gray: 0.1, alpha: 1)
                ctx.fill(CGRect(x: 20, y: 50, width: 150, height: 190))
            }
            try Frame(image: ctx.makeImage()!, dpi: 72).save(url)
            return url
        }
        let a = try fixture(1), b = try fixture(2, blank: true), c = try fixture(10)
        let bad = dir.appendingPathComponent("page3.png")
        try Data([1]).write(to: bad)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link.png"), withDestinationURL: c)
        let files = try Workspace.batchFiles(in: dir)
        precondition(files.map(\.lastPathComponent) == [a,b,bad,c].map(\.lastPathComponent))
        model.enqueue(files: Array(files.prefix(2)))
        model.pauseBatch()
        wait { model.batchPaused && model.request == nil }
        model.enqueue(files: Array(files.dropFirst(2)))
        precondition(model.batch[0].status == .done && model.batchPending == 3 && model.batchPaused)
        model.pauseBatch()
        idle()
        precondition(model.batch.map(\.status) == [.done, .blank, .failed, .done])
        precondition(model.pages.count == 2)
        model.editPages(turns: 1)
        idle()
        try fm.removeItem(at: bad)
        _ = try fixture(3)
        model.retryBatch()
        idle()
        let crop = CGRect(x: 0.125, y: 0.125, width: 0.75, height: 0.75)
        model.editPages(crop: crop)
        idle()
        model.retryBatch(model.batch[1].id)
        idle()
        let widths = try model.pages.map { try $0.read().w }
        precondition(widths == [201,202,203,210])
        precondition(model.pages[2].record.crop == crop && model.pages[3].record.turns == 1)
        print("Natural order, pause, blank detection and PDF retry after rotate/crop OK")
        model.clearBatch()
        model.enqueue(files: [a,c])
        model.cancelBatch()
        idle()
        precondition(model.batch.allSatisfy { $0.status == .cancelled } && model.pages.count == 4)
        model.clearBatch()
        model.enqueue(files: [a,c])
        model.suspend()
        wait { model.batchPaused && model.request == nil }
        precondition(model.batchPending == 2)
        model.pauseBatch()
        idle()
        precondition(model.pages.count == 6)
        print("Cancel, suspend and resume OK")
        model.clearBatch()
        model.load([a,b,c])
        idle()
        model.edit { $0.rotate(right: true) }
        idle()
        model.setChain([.gaussian, .contrast, .sauvola])
        model.batchOptions.png = true
        model.batchOptions.bounds = true
        model.batchOptions.deskew = true
        model.enqueue(tabs: [model.tabs[0], model.tabs[2]])
        idle()
        precondition(model.batch.allSatisfy { $0.steps == [.gaussian, .contrast, .sauvola] && $0.threshold == nil })
        let outputs = try model.batch.map { try Frame.load($0.destination!) }
        precondition(outputs[0].w < 201 && outputs[1].w > outputs[0].w && model.pages.count == 6)
        precondition(model.batch[1].destination?.lastPathComponent == "Page-0002.png")
        if offline { precondition(!model.backend.running && model.native) }
        print("Open tabs, manual edits, auto bounds, deskew and numbered PNG OK")
    }
}
