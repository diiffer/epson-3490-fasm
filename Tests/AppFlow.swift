import Foundation
import ImageIO

@main
struct AppFlow {
    static func main() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SCANLINE_BUILD_DIR"] ?? "build", isDirectory: true)
        let dir = root.appendingPathComponent("flow-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = Backend(binary: root.appendingPathComponent("Scanline.app/Contents/Resources/server"))
        defer { engine.stop() }
        let job = ScanRequest()
        let session = try engine.start(job)
        let file = dir.appendingPathComponent("colors.png")
        let bytes: [UInt8] = [255,0,0,255, 0,255,0,255, 0,0,255,255, 0,0,0,255,
                              255,255,255,255, 128,128,128,255, 80,80,80,255, 10,10,10,255, 85,85,85,255]
        let image = CGImage(width: 3, height: 3, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil,
                            shouldInterpolate: false, intent: .defaultIntent)!
        try Frame(image: image, dpi: 300).save(file)
        let source = try Frame.load(file)
        let rgb = try source.rgb(job)
        let gray: [UInt8] = [76,149,28,0,255,128,80,10,85]
        for mode in 1...3 {
            let out = try job.process(rgb, width: 3, height: 3, jobs: 4, threshold: mode == 2 ? 128 : nil,
                                      median: mode == 3, session: session)
            var expected = gray
            if mode == 2 { expected = gray.map { $0 >= 128 ? 255 : 0 } }
            if mode == 3 { expected[4] = 80 }
            precondition(out == Data(expected))
            let url = dir.appendingPathComponent("filtered-\(mode).png")
            try source.grayscale(out).save(url)
            let saved = try Frame.load(url)
            precondition(saved.w == 3 && saved.h == 3 && abs(saved.dpi-300) < 1)
            print("Mode", mode, "OK")
        }
        var page = Data(repeating: 40, count: 240*180*3)
        for y in 20..<160 {
            for x in 30..<210 {
                let i = (y*240+x)*3
                for k in 0..<3 { page[i+k] = 235 }
            }
        }
        page[12] = 255
        func analyze(_ pixels: Data, _ mode: ScanRequest.Analysis) throws -> [Int32] {
            let bytes = try job.process(pixels, width: 240, height: 180, jobs: 4,
                                        threshold: nil, median: false, session: session, analysis: mode)
            return bytes.withUnsafeBytes { Array($0.bindMemory(to: Int32.self)) }
        }
        let bounds = try analyze(page, .bounds)
        precondition(bounds == [30,20,210,160])
        let blank = Data(repeating: 255, count: page.count)
        let empty = try analyze(blank, .bounds)
        precondition(empty[2] == 0 && empty[3] == 0)
        print("Bounds OK")
        for k in [-32, 0, 32] {
            var lines = blank
            for x in 10..<230 {
                for row in stride(from: 30, through: 150, by: 20) {
                    let y = row + ((k*x+256) >> 9)
                    for i in 0..<3 { lines[(240*y+x)*3+i] = 0 }
                }
            }
            let slope = try analyze(lines, .deskew)
            precondition(abs(Int(slope[0]) - k) <= 1)
        }
        let noSlope = try analyze(blank, .deskew)
        precondition(noSlope == [0,0,0,0])
        print("Deskew OK")
        var shadow = blank
        for y in 0..<180 {
            for x in 0..<240 {
                let value: UInt8 = (x == 100 || y == 90) ? 35 : UInt8(170 + x/4 + y/8)
                for c in 0..<3 { shadow[(y*240+x)*3+c] = value }
            }
        }
        var previous: Data?
        for jobs: UInt8 in [1, 4, 8] {
            let clean = try job.process(shadow, width: 240, height: 180, jobs: jobs,
                                        threshold: nil, median: false, session: session, paper: true)
            if let previous { precondition(previous == clean) }
            previous = clean
            for i in clean.indices {
                precondition(i%240 == 100 || i/240 == 90 ? clean[i] < 70 : clean[i] == 255)
            }
        }
        let tiny = try job.process(Data([0,0,0]), width: 1, height: 1, jobs: 8,
                                   threshold: nil, median: false, session: session, paper: true)
        precondition(tiny == Data([0]))
        print("Paper cleanup OK")
        do { try source.save(file); fatalError("Overwrite") } catch { print("Overwrite blocked") }
        do { try Frame.validate(10000, 10000); fatalError("Limit") } catch { print("Size limit OK") }
        let a4 = Data(repeating: 175, count: 2480 * 3508 * 3)
        let processed = try job.process(a4, width: 2480, height: 3508, jobs: 8,
                                        threshold: nil, median: false, session: session, paper: true)
        precondition(processed.count == 2480 * 3508 && processed.allSatisfy { $0 == 255 })
        print("A4 over isolated channel OK")
        let adaptive = try job.process(a4, width: 2480, height: 3508, jobs: 4, threshold: nil,
                                       median: false, session: session, pipeline: [.contrast, .sauvola], batch: true)
        precondition(adaptive == processed)
        print("A4 contrast and Sauvola in batch mode OK")
        let chain: [FilterStep] = [.median, .clean, .binary]
        let document = try job.process(a4, width: 2480, height: 3508, jobs: 4, threshold: 200,
                                       median: false, session: session, pipeline: chain)
        precondition(document == processed)
        let reversed = try job.process(a4, width: 2480, height: 3508, jobs: 4, threshold: 200,
                                       median: false, session: session, pipeline: Array(chain.reversed()))
        precondition(reversed.count == document.count && reversed.allSatisfy { $0 == 0 })
        for steps: [FilterStep] in [[], [.clean], [.binary, .binary]] {
            do {
                _ = try job.process(rgb, width: 3, height: 3, jobs: 1, threshold: 128,
                                    median: false, session: session, pipeline: steps)
                fatalError("Invalid pipeline accepted")
            } catch is Failure {}
        }
        print("A4 pipeline, reversed order and request validation OK")
        Backend.recover()
        precondition(engine.running)
        engine.interrupt()
        let deadline = Date().addingTimeInterval(8)
        while engine.running && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        precondition(!engine.running)
        print("Control channel shutdown OK")
        let next = try engine.start(job)
        precondition(next.token.count == 32 && session.token != next.token && session.name != next.name)
        let again = try job.process(rgb, width: 3, height: 3, jobs: 1, threshold: nil, median: false, session: next)
        precondition(again == Data(gray))
        print("Restart and key rotation OK")
        job.cancel()
        do { try job.check(); fatalError("Cancel") } catch is CancellationError { print("Cancellation OK") }
    }
}
