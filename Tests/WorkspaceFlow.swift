import SwiftUI

@main
struct WorkspaceFlow {
    @MainActor static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let offline = CommandLine.arguments.contains("--offline")
        let model = Workspace(defaults: defaults, offline: offline)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        func wait(expectError: Bool = false) {
            let deadline = Date().addingTimeInterval(15)
            while model.task != nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(model.task == nil && (model.error != nil) == expectError, model.error ?? "Тайм-аут")
        }
        precondition(model.chain == [.median, .clean, .binary])
        model.toggleStep(.otsu)
        precondition(model.chain.count == 3 && !model.chain.contains(.otsu))
        model.chainMode = true
        model.setChain([.median, .clean, .binary])
        model.moveStep(.clean, to: .median)
        model.toggleStep(.binary)
        precondition(model.chain == [.clean, .median] && !model.usesThreshold)
        model.toggleStep(.median)
        model.toggleStep(.clean)
        precondition(model.chain == [.clean])
        model.toggleStep(.median)
        model.toggleStep(.binary)
        model.threshold = 147
        model.filter = .clean
        let restored = Workspace(defaults: defaults)
        precondition(restored.chainMode && restored.chain == [.clean, .median, .binary])
        precondition(restored.usesThreshold && restored.threshold == 147)
        model.folder = folder
        precondition(Workspace(defaults: defaults).folder.path == folder.path)
        let urls = try [80, 120, 160].map { width in
            let url = folder.appendingPathComponent("\(width).png")
            let ctx = CGContext(data: nil, width: width, height: 100, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            if width == 120 {
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 100))
            }
            try Frame(image: ctx.makeImage()!, dpi: 300).save(url)
            return url
        }
        model.load(urls + [urls[0]])
        wait()
        precondition(model.tabs.count == 3 && model.source?.w == 80)
        let ids = model.tabs.map(\.id)
        model.edit { $0.rotate(right: true) }
        wait()
        precondition(model.source?.w == 100 && model.active?.dirty == true)
        if CommandLine.arguments.contains("--fasm") || offline {
            model.fraction = 1
            model.process()
            wait()
            precondition(model.output?.w == 100 && model.display == .compare)
            precondition(model.fraction == 0.5 && !model.resultOutdated)
            precondition(model.active?.outputNote?.contains("147") == true)
            model.threshold = 148
            precondition(model.resultOutdated)
            model.threshold = 147
            precondition(!model.resultOutdated)
            let resultURL = folder.appendingPathComponent("result.png")
            model.savePNG(to: resultURL)
            wait()
            precondition(model.active?.outputSaved == true && model.active?.dirty == true)
            model.display = .original
            model.savePNG(to: resultURL)
            wait(expectError: true)
            precondition(model.active?.dirty == true)
            model.error = nil
            model.savePNG(to: folder.appendingPathComponent("edit.png"))
            wait()
            precondition(model.active?.dirty == false)
            model.display = .compare
            print("Independent PNG exports and overwrite guard OK")
            model.autoEnhance()
            wait()
            precondition(model.active?.brightness?.bins.reduce(0, +) == 8000 && model.active?.brightness?.otsu == 128)
            precondition(model.chainMode && model.active?.outputNote?.contains("147") == true)
            model.chainMode = false
            model.select(ids[1])
            precondition(model.output == nil && model.display == .original)
            model.fraction = 0
            model.process()
            wait()
            precondition(model.fraction == 0.5)
            precondition(model.active?.outputNote?.contains("Удалить фон") == true)
            precondition(model.active?.brightness == nil)
            model.fraction = 0.3
            model.autoEnhance()
            wait()
            precondition(model.filter == .otsu && model.display == .compare && !model.usesThreshold)
            precondition(model.fraction == 0.3 && !model.resultOutdated)
            precondition(model.active?.brightness?.bins.reduce(0, +) == 12000 && model.active?.brightness?.otsu == 1)
            precondition(model.active?.outputNote?.contains("Оцу") == true)
            model.filter = .invert
            model.analyze(.histogram)
            wait()
            precondition(model.resultOutdated)
            model.display = .original
            precondition(!model.resultOutdated)
            model.display = .filtered
            precondition(model.resultOutdated)
            model.filter = .otsu
            precondition(!model.resultOutdated)
            model.chainMode = true
            model.setChain([.contrast, .sharpen, .otsu])
            precondition(model.resultOutdated)
            model.process()
            wait()
            precondition(!model.resultOutdated)
            precondition(model.active?.outputNote?.contains("Контраст → Резкость → Оцу") == true)
            precondition(Workspace(defaults: defaults).chain == [.contrast, .sharpen, .otsu])
            print("Histogram, auto selection, comparison and enhanced chain OK")
            model.select(ids[0])
            precondition(model.note.contains("147") && model.resultOutdated)
            precondition(model.output?.w == 100 && model.display == .compare)
        }
        model.zoom = 2
        model.fraction = 0.3
        model.addPage()
        wait()
        model.cycle(1)
        precondition(model.source?.w == 120 && model.active?.history.isEmpty == true && model.zoom == 1)
        model.move(ids[0], to: ids[2])
        precondition(model.tabs.map(\.id) == [ids[1], ids[2], ids[0]] && model.activeID == ids[1])
        model.cycle(-1)
        precondition(model.zoom == 2 && model.fraction == 0.3)
        model.undoEdit()
        wait()
        precondition(model.source?.w == 80 && model.active?.dirty == false)
        precondition(model.active?.brightness == nil)
        model.select(ids[1])
        model.load([urls[0]])
        wait()
        model.redoEdit()
        wait()
        precondition(model.source?.w == 100 && model.tabs.count == 3)
        model.undoEdit()
        wait()
        model.edit { $0.rotate(right: false) }
        wait()
        precondition(model.active?.future.isEmpty == true)
        for name in ["120", "../bad", " "] {
            do {
                try model.rename(ids[0], stem: name)
                fatalError("Недопустимое имя принято")
            } catch is Failure {}
        }
        try model.rename(ids[0], stem: "Лист")
        precondition(model.active?.title == "Лист.png" && !FileManager.default.fileExists(atPath: urls[0].path))
        let original = try Frame.load(model.active!.url)
        precondition(original.w == 80)
        model.closeFile(ids[1])
        precondition(model.activeID == ids[0])
        model.closeFile(ids[0])
        precondition(model.activeID == ids[2])
        model.closeFile(ids[2])
        let page = try model.pages[0].read()
        precondition(page.w == 100 && model.source == nil && model.tabs.isEmpty)
        model.load([urls[1], urls[0]])
        wait(expectError: true)
        precondition(model.tabs.count == 1 && model.source?.w == 120)
        model.error = nil
        let pdf = folder.appendingPathComponent("source.pdf")
        try PDFDraft.export(model.pages, to: pdf)
        model.load([pdf, urls[1], urls[2]])
        wait()
        precondition(model.showPages && model.pages.count == 4 && model.tabs.count == 1)
        let order = model.pages.map(\.id)
        model.choose(order[0])
        model.choose(order[1], range: true)
        model.movePages(order[0], to: order[3])
        precondition(model.pages.map(\.id) == [order[2], order[3], order[0], order[1]])
        model.editPages(duplicate: true)
        wait()
        precondition(model.selected.count == 2 && model.pages.count == 6)
        model.deletePages()
        precondition(model.pages.count == 4)
        model.undoPDF()
        precondition(model.pages.count == 6)
        model.undoPDF(redo: true)
        precondition(model.pages.count == 4)
        model.undoPDF()
        model.undoPDF()
        model.undoPDF()
        precondition(model.pages.map(\.id) == order)
        model.choose(order[1])
        let oldSize = model.pages[1].size
        model.editPages(turns: 1)
        wait()
        precondition(model.pages[1].size.width == oldSize.height)
        model.editPages(crop: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        wait()
        precondition(model.pages[1].size.width == oldSize.height / 2 && model.pdfRedo.isEmpty)
        model.clearPDF()
        precondition(!model.pdfChanged && model.pages.isEmpty && model.pdfUndo.isEmpty)
        model.addPage()
        wait()
        model.undoPDF()
        precondition(model.pages.isEmpty && model.pdfUndo.isEmpty && model.canClearPDF)
        model.clearPDF()
        precondition(!model.canClearPDF && model.pdfRedo.isEmpty)
        if offline { precondition(!model.backend.running && model.native && !defaults.bool(forKey: "native")) }
        print("Workspace and PDF history OK")
    }
}
