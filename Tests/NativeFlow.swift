import Foundation
import CoreGraphics

@main
struct NativeFlow {
    static func fixture(_ w: Int, _ h: Int) -> Frame {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let ptr = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<h {
            for x in 0..<w {
                let i = y*ctx.bytesPerRow + x*4
                for c in 0..<3 { ptr[i+c] = UInt8(truncatingIfNeeded: x*17+y*59+c*31+x*y) }
            }
        }
        return Frame(image: ctx.makeImage()!, dpi: 300)
    }

    static func main() throws {
        let job = ScanRequest()
        let root = ProcessInfo.processInfo.environment["SCANLINE_BUILD_DIR"] ?? "build"
        let server = URL(fileURLWithPath: root + "/Scanline.app/Contents/Resources/server")
        let backend = Backend(binary: server)
        defer { backend.stop() }
        let native = ImageProcessor(backend: nil, jobs: 1, job: job)
        let fasm = ImageProcessor(backend: backend, jobs: 4, job: job)
        let modes: [ScanRequest.Analysis] = [.bounds,.deskew,.page,.histogram,.fold]
        let chains = [[]] + FilterStep.allCases.map { [$0] } +
                     [[.automatic,.invert], [.median,.automatic,.clean], [.median,.clean,.binary], [.contrast,.gaussian,.sauvola], [.sobel,.invert,.otsu]]
        var checks = 0
        for (w,h) in [(1,1),(2,9),(17,1),(90,72),(211,130)] {
            let frame = fixture(w,h)
            for mode in modes {
                let a = try native.analyze(frame, mode: mode)
                let b = try fasm.analyze(frame, mode: mode)
                precondition(a == b, "Analysis \(mode) \(w)x\(h)")
                checks += 1
            }
            for steps in chains {
                let t: UInt8? = steps.contains(.binary) ? 127 : nil
                let a = try native.apply(frame, steps: steps, threshold: t)
                let b = try fasm.apply(frame, steps: steps, threshold: t, batch: true)
                precondition(a.image.dataProvider!.data! as Data == b.image.dataProvider!.data! as Data,
                             "Filters \(steps) \(w)x\(h)")
                checks += 1
            }
        }
        let a4 = fixture(2480,3508)
        let out = try native.apply(a4, steps: [.contrast,.gaussian,.sauvola], threshold: nil)
        let ref = try fasm.apply(a4, steps: [.contrast,.gaussian,.sauvola], threshold: nil)
        precondition(out.image.dataProvider!.data! as Data == ref.image.dataProvider!.data! as Data)
        let paper = try native.apply(a4, steps: [.automatic], threshold: nil)
        let other = try fasm.apply(a4, steps: [.automatic], threshold: nil)
        precondition(paper.image.dataProvider!.data! as Data == other.image.dataProvider!.data! as Data)
        job.cancel()
        do { _ = try native.apply(a4, steps: [.median], threshold: nil); fatalError("Cancel") }
        catch is CancellationError {}
        print("Native vs FASM", checks, "comparisons, A4 and cancel OK")
    }
}
