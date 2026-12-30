import Foundation
import CoreImage

// Центр и размеры в пикселях исходного снимка, угол по часовой стрелке.
struct PhotoBox: Identifiable, Equatable, Codable {
    private(set) var id = UUID()
    var center: CGPoint
    var size: CGSize
    var degrees: Double = 0
    var included = true

    var radians: CGFloat { degrees * .pi / 180 }

    func extract(_ source: Frame, maxSide: CGFloat? = nil) throws -> Frame {
        let scale = min(1, (maxSide ?? max(size.width, size.height)) / max(size.width, size.height))
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        try Frame.validate(w, h)
        let space = source.image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure("Не удалось создать цветной кадр") }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.scaleBy(x: scale, y: scale)
        ctx.rotate(by: radians)
        ctx.translateBy(x: -center.x, y: center.y - CGFloat(source.h))
        ctx.draw(source.image, in: CGRect(x: 0, y: 0, width: source.w, height: source.h))
        guard let image = ctx.makeImage() else { throw Failure("Не удалось извлечь фотографию") }
        return Frame(image: image, dpi: source.dpi * scale)
    }

    static func detect(_ source: Frame, backend: Backend, job: ScanRequest, jobs: UInt8) throws -> [PhotoBox] {
        let preview = try Edits().apply(to: source, maxSide: 1600)
        let bytes = try job.process(preview.rgb(job), width: preview.w, height: preview.h, jobs: jobs,
                                    threshold: nil, median: false, session: backend.start(job), analysis: .photos)
        let values = bytes.withUnsafeBytes { raw in
            (0..<81).map { Int(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self)) }
        }
        guard (0...16).contains(values[0]) else { throw Failure("Некорректное число фотографий") }
        let sx = CGFloat(source.w) / CGFloat(preview.w), sy = CGFloat(source.h) / CGFloat(preview.h)
        var boxes = [PhotoBox]()
        for n in 0..<values[0] {
            let i = 1 + 5*n
            let k = CGFloat(values[i+4])
            let u = CGFloat(values[i]+values[i+1]) / 2, v = CGFloat(values[i+2]+values[i+3]) / 2
            let norm = 256*256 + k*k
            let x = ((256*u - k*v) / norm + 0.5) * sx
            let y = ((k*u + 256*v) / norm + 0.5) * sy
            // Сохраняем небольшой запас по краям после уменьшения превью.
            let w = (CGFloat(values[i+1]-values[i]) / sqrt(norm) + 4) * sx
            let h = (CGFloat(values[i+3]-values[i+2]) / sqrt(norm) + 4) * sy
            guard abs(k) <= 72, x >= 0, x < CGFloat(source.w), y >= 0, y < CGFloat(source.h),
                  w >= 8, h >= 8, w <= 2 * CGFloat(source.w), h <= 2 * CGFloat(source.h) else {
                throw Failure("Некорректная рамка фотографии")
            }
            boxes.append(PhotoBox(center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h),
                                  degrees: atan(k / 256) * 180 / .pi))
        }
        return boxes
    }
}

struct PhotoRGB {
    let bins: [[Int]]
    let frame: Frame

    init(_ frame: Frame, backend: Backend?, job: ScanRequest, jobs: UInt8) throws {
        self.frame = frame
        guard let backend else {
            var counts = Array(repeating: Array(repeating: 0, count: 256), count: 3)
            let pixels = try frame.rgb(job)
            for i in stride(from: 0, to: pixels.count, by: 3) {
                for channel in 0..<3 { counts[channel][Int(pixels[i + channel])] += 1 }
            }
            bins = counts
            return
        }
        let data = try job.process(frame.rgb(job), width: frame.w, height: frame.h, jobs: jobs,
                                   threshold: nil, median: false, session: backend.start(job), analysis: .rgb)
        bins = data.withUnsafeBytes { raw in
            (0..<3).map { c in
                (0..<256).map { i in Int(raw.loadUnaligned(fromByteOffset: (c*256+i)*4, as: UInt32.self)) }
            }
        }
        guard bins.allSatisfy({ $0.reduce(0, +) == frame.w*frame.h }) else {
            throw Failure("Некорректная гистограмма RGB")
        }
    }

    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                      .cacheIntermediates: false])

    func restore(_ source: Frame, amount: Double) throws -> Frame {
        guard amount > 0 else { return source }
        // Убираем крайние 2% значений каждого канала, не усиливаем шум ровного фона.
        var gains = [CGFloat](), shifts = [CGFloat]()
        for channel in bins {
            let skip = frame.w * frame.h / 50
            var low = 0, high = 255
            var count = skip
            while count >= channel[low] { count -= channel[low]; low += 1 }
            count = skip
            while count >= channel[high] { count -= channel[high]; high -= 1 }
            let strength = high - low >= 40 ? min(1, amount) : 0
            let factor = strength / Double(max(1, high - low))
            gains.append(1 - strength + factor * 255)
            shifts.append(-Double(low) * factor)
        }
        let image = CIImage(cgImage: source.image).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gains[0], y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gains[1], z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gains[2], w: 0),
            "inputBiasVector": CIVector(x: shifts[0], y: shifts[1], z: shifts[2], w: 0)
        ])
        guard let corrected = Self.context.createCGImage(image, from: image.extent, format: .RGBA8,
                                                          colorSpace: source.image.colorSpace) else {
            throw Failure("Не удалось восстановить цвета")
        }
        return Frame(image: corrected, dpi: source.dpi)
    }
}

struct PhotoExport: Codable {
    let box: PhotoBox
    let amount: Double
    let format: PhotoFormat
    let openTab: Bool

    func render(_ source: Frame, backend: Backend, job: ScanRequest, jobs: UInt8) throws -> Frame {
        let crop = try box.extract(source)
        try job.check()
        guard amount > 0 else { return crop }
        let rgb = try PhotoRGB(box.extract(source, maxSide: 800), backend: backend, job: job, jobs: jobs)
        return try rgb.restore(crop, amount: amount)
    }
}
