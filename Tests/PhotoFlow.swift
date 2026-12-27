import SwiftUI
import ImageIO

@main
struct PhotoFlow {
    static func fixture() -> Frame {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: 1400, height: 1100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1400, height: 1100))
        for (x, y, angle) in [(355.0, 620.0, 0.0), (1030.0, 490.0, -8.0)] {
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: angle * .pi / 180)
            ctx.setFillColor(red: 0.24, green: 0.31, blue: 0.46, alpha: 1)
            ctx.fill(CGRect(x: -260, y: -390, width: 520, height: 780))
            ctx.setFillColor(red: 0.75, green: 0.59, blue: 0.36, alpha: 1)
            ctx.fill(CGRect(x: -234, y: -360, width: 468, height: 720))
            ctx.setFillColor(red: 0.72, green: 0.24, blue: 0.18, alpha: 1)
            ctx.fill(CGRect(x: -234, y: 180, width: 468, height: 180))
            ctx.restoreGState()
        }
        return Frame(image: ctx.makeImage()!, dpi: 300)
    }

    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let suite = UUID().uuidString
        let folder = fm.temporaryDirectory.appendingPathComponent(suite)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("source.png")
        let defaults = UserDefaults(suiteName: suite)!
        let offline = CommandLine.arguments.contains("--offline")
        let model = Workspace(defaults: defaults, offline: offline)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: folder)
        }
        func wait() {
            let end = Date().addingTimeInterval(90)
            while model.task != nil && Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            precondition(model.task == nil && model.error == nil, model.error ?? "Timeout")
        }
        try fixture().save(file)
        let original = try Data(contentsOf: file)
        model.load([file])
        wait()
        let input = model.source!
        precondition(input.image.colorSpace?.name == CGColorSpace.displayP3)
        let job = ScanRequest()
        let boxes: [PhotoBox]
        if offline {
            let size = CGSize(width: 524, height: 784)
            boxes = [PhotoBox(center: CGPoint(x: 355, y: 480), size: size),
                     PhotoBox(center: CGPoint(x: 1030, y: 610), size: size, degrees: 8)]
        } else {
            boxes = try PhotoBox.detect(input, backend: model.backend, job: job, jobs: 4)
        }
        precondition(boxes.count == 2 && abs(boxes[0].degrees) < 0.2 && abs(boxes[1].degrees - 8) < 0.4)
        let crop = try boxes[1].extract(input)
        let data = try crop.rgb(job)
        precondition(abs(crop.w-524) < 4 && abs(crop.h-784) < 4)
        for y in [10, crop.h-11] {
            for x in [10, crop.w-11] {
                let i = (y*crop.w+x)*3
                precondition(data[i+2] > data[i] && data[i] < 130)
            }
        }
        for x in [50, crop.w-51] {
            let i = (80*crop.w+x)*3
            precondition(data[i] > 170 && data[i+1] < 100)
        }
        if offline {
            print("Manual frames, rotation and four corners OK")
        } else {
            let rgb = try PhotoRGB(crop, backend: model.backend, job: job, jobs: 2)
            let enhanced = try rgb.restore(crop, amount: 0.7)
            let corrected = try enhanced.rgb(job)
            precondition(corrected != data && enhanced.image.colorSpace?.name == CGColorSpace.displayP3)
            print("Two photos, rotation, four corners, RGB and color restoration OK")
        }
        for format in PhotoFormat.allCases {
            model.clearBatch()
            model.select(model.tabs[0].id)
            model.enqueuePhotos(boxes, amount: !offline && format == .png ? 0.7 : 0, format: format,
                                openTabs: format == .tiff, folder: folder)
            wait()
            precondition(model.batch.count == 2 && model.tabs.count == 3)
            for item in model.batch {
                precondition(item.status == .done, item.detail)
                let url = item.destination!
                let saved = try Frame.load(url)
                let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
                precondition(CGImageSourceGetType(src) as String? == format.type.identifier)
                precondition(saved.image.colorSpace?.name == CGColorSpace.displayP3 && abs(saved.dpi-300) < 1)
                precondition(abs(saved.w-524) < 4 && abs(saved.h-784) < 4)
            }
            let target = model.batch[1].destination!
            let before = try Data(contentsOf: target)
            model.enqueuePhotos(boxes, amount: 0, format: format, openTabs: false, folder: folder)
            let after = try Data(contentsOf: target)
            precondition(model.error != nil && before == after)
            model.error = nil
            print(format.rawValue, "batch, profile, DPI, size and overwrite guard OK")
        }
        model.clearBatch()
        var picked = boxes
        picked[0].included = false
        let subfolder = folder.appendingPathComponent("selected")
        try fm.createDirectory(at: subfolder, withIntermediateDirectories: false)
        model.enqueuePhotos(picked, amount: 0, format: .png, openTabs: false, folder: subfolder)
        wait()
        let remaining = try Data(contentsOf: file)
        precondition(model.batch.count == 1 && model.batch[0].status == .done && remaining == original)
        if offline { precondition(model.native && !model.backend.running) }
        print("Selection and unchanged sheet OK")
    }
}
