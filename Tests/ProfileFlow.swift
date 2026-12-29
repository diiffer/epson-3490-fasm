import SwiftUI
import PDFKit

@main
struct ProfileFlow {
    @MainActor static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let offline = CommandLine.arguments.contains("--offline")
        let model = Workspace(defaults: defaults, offline: offline)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        func wait() {
            let end = Date().addingTimeInterval(30)
            while model.task != nil && Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(model.task == nil && model.error == nil, model.error ?? "Timeout")
        }
        let presets = ScanProfile.builtins
        let supported = Scanner.resolutions
        precondition(model.profile == nil && model.exportFormat == .png && presets.count == 7)
        for profile in presets {
            precondition(model.useProfile(profile, supported: supported))
            precondition(model.settingsProfile == profile)
            precondition(model.exportFormat == profile.output)
        }
        precondition(!model.useProfile(presets[0], supported: [150]))
        precondition(model.dpi == 150 && model.profile == presets.last)
        model.error = nil
        model.task = "Busy"
        precondition(!model.useProfile(presets[0], supported: supported))
        model.task = nil
        var item = ScanProfile(name: "Лекции", chain: [.automatic, .binary], threshold: 158,
                               jobs: 2, output: .png, pattern: "{profile}-{n}")
        try model.profiles.store(item)
        precondition(model.useProfile(item, supported: supported))
        for button in EpsonButton.allCases { model.profiles.bind(button, to: item.id) }
        let next = Workspace(defaults: defaults, offline: offline)
        precondition(next.settingsProfile == item && next.profile == item && next.native == model.native)
        for button in EpsonButton.allCases { precondition(next.profiles.bound(to: button) == item) }
        next.shutdown()
        item.name = "Семинары"
        try model.profiles.store(item)
        precondition(model.profiles.custom.count == 1 && model.profiles.bound(to: .pdf) == item)
        model.profiles.remove(item.id)
        precondition(model.profile == nil && model.profiles.custom.isEmpty && model.profiles.buttons.isEmpty)
        let invalid = [ScanProfile(name: "архив"), ScanProfile(name: "Bad", dpi: 3200),
                       ScanProfile(name: "A", chain: [.clean, .clean]), ScanProfile(name: "B", jobs: 10),
                       ScanProfile(name: "C", pattern: "../{n}"), ScanProfile(name: "D", pattern: "{unknown}")]
        for bad in invalid {
            do { try model.profiles.store(bad); fatalError("Invalid profile") }
            catch is Failure {}
        }
        defaults.set(Data([0,1,2]), forKey: ProfileLibrary.key)
        precondition(ProfileLibrary.read(defaults).all == presets)
        print("Profiles, bindings, persistence, invalid settings and removal OK")

        let ctx = CGContext(data: nil, width: 120, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 100))
        ctx.setFillColor(red: 0.9, green: 0.7, blue: 0.6, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 100))
        let frame = Frame(image: ctx.makeImage()!, dpi: 300)
        model.folder = dir
        for profile in presets {
            precondition(model.useProfile(profile, supported: supported))
            let url = dir.appendingPathComponent(profile.id + ".tiff")
            try frame.save(url, format: .tiff)
            let original = try Data(contentsOf: url)
            model.load([url], scanned: true)
            wait()
            precondition(model.showOCR == (profile.output == .searchable))
            model.showOCR = false
            precondition((model.output != nil) == (model.colorFilter != .color))
            if profile.output == .searchable { continue }
            let dest = dir.appendingPathComponent(profile.filename(in: dir))
            model.exportFrame(to: dest, format: profile.output)
            wait()
            precondition(model.lastFile == dest && profile.filename(in: dir) != dest.lastPathComponent)
            if let image = profile.output.image {
                let src = CGImageSourceCreateWithURL(dest as CFURL, nil)!
                precondition(CGImageSourceGetType(src) as String? == image.type.identifier)
                let saved = try Frame.load(dest)
                precondition(saved.w == 120 && saved.h == 100 && saved.image.colorSpace?.model == .rgb)
            } else { precondition(PDFDocument(url: dest)?.pageCount == 1 && model.pages.isEmpty) }
            model.exportFrame(to: dest, format: profile.output)
            precondition(model.error != nil)
            model.error = nil
            let unchanged = try Data(contentsOf: url)
            precondition(unchanged == original)
        }
        print("Synthetic capture, automatic processing, OCR panel, color, PDF/TIFF/JPEG and filename guards OK")
        model.batchOptions.skipBlank = false
        model.batchOptions.png = true
        for id in ["archive", "photo", "document"] {
            let item = presets.first { $0.id == id }!
            precondition(model.useProfile(item, supported: supported))
            model.enqueue(files: [dir.appendingPathComponent(id + ".tiff")])
            wait()
            let entry = model.batch.last!
            precondition(entry.status == .done && entry.color == model.colorFilter && entry.steps == model.selectedSteps)
            let page = try Frame.load(entry.destination!)
            precondition(page.w == 120 && page.h == 100)
            if id != "document" { precondition(page.image.colorSpace?.model == .rgb) }
        }
        print("Color and automatic batch profiles OK")
    }
}
