import Foundation
import CoreGraphics
import ImageIO

struct Frame {
    let image: CGImage
    let dpi: Double
    var w: Int { image.width }
    var h: Int { image.height }

    static func validate(_ w: Int, _ h: Int) throws {
        guard w > 0, h > 0, w <= limit / 3 / h else {
            throw Failure("Кадр больше 128 МиБ в RGB. Уменьши область или разрешение.")
        }
    }

    static func load(_ url: URL) throws -> Frame {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw Failure("Не удалось прочитать изображение. Выбери TIFF, JPEG, HEIC или PNG.")
        }
        try validate(w, h)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw Failure("Не удалось декодировать изображение")
        }
        return Frame(image: cg, dpi: (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72)
    }

    func rgb(_ request: ScanRequest) throws -> Data {
        try Frame.validate(w, h)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                      CGBitmapInfo.byteOrder32Big.rawValue),
              let ptr = ctx.data else { throw Failure("Недостаточно памяти для RGB") }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(bounds)
        ctx.draw(image, in: bounds)
        var data = Data(count: w*h*3)
        try data.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: UInt8.self)
            for y in 0..<h {
                if y % 64 == 0 { try request.check() }
                let row = ptr.advanced(by: y * ctx.bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w {
                    let i = (y*w+x)*3
                    dst[i] = row[x*4]
                    dst[i+1] = row[x*4+1]
                    dst[i+2] = row[x*4+2]
                }
            }
        }
        return data
    }

    func grayscale(_ pixels: Data) throws -> Frame {
        guard pixels.count == w*h, let provider = CGDataProvider(data: pixels as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw Failure("Некорректный ответ FASM") }
        return Frame(image: cg, dpi: dpi)
    }

    func save(_ url: URL) throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw Failure("Не удалось создать PNG")
        }
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi,
                                                kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("Не удалось записать PNG") }
        let folder = url.deletingLastPathComponent()
        let capacity = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let capacity, capacity < data.length { throw Failure("На диске недостаточно места") }
        let tmp = folder.appendingPathComponent(".\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try (data as Data).write(to: tmp, options: .withoutOverwriting)
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
