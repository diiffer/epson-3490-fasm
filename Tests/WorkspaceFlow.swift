import SwiftUI

@main
struct WorkspaceFlow {
    @MainActor static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let model = Workspace(defaults: defaults)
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
        model.folder = folder
        precondition(Workspace(defaults: defaults).folder.path == folder.path)
        let urls = try [80, 120, 160].map { width in
            let url = folder.appendingPathComponent("\(width).png")
            let ctx = CGContext(data: nil, width: width, height: 100, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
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
        if CommandLine.arguments.contains("--fasm") {
            model.process()
            wait()
            precondition(model.output?.w == 100 && model.display == .compare)
            model.select(ids[1])
            precondition(model.output == nil && model.display == .original)
            model.select(ids[0])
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
        print("Workspace OK")
    }
}
