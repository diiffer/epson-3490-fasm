import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PhotoFormat: String, CaseIterable, Codable {
    case tiff = "TIFF", jpeg = "JPEG", png = "PNG"
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue.lowercased() }
    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        case .png: return .png
        }
    }
}

struct Frame {
    let image: CGImage
    let dpi: Double
    var w: Int { image.width }
    var h: Int { image.height }

    // Драйвер сохраняет обычный TIFF. Оставляем запас до границы 32-битных смещений.
    static let captureLimit = 3*1024*1024*1024
    static func captureBytes(_ w: Int, _ h: Int, bits: Int) throws -> Int {
        guard (bits == 8 || bits == 16), w > 0, h > 0, w <= captureLimit/(bits/8)/3/h else {
            throw Failure("Уменьши область или dpi. Для захвата TIFF доступно до 3 ГиБ.")
        }
        return w*h*3*(bits/8)
    }

    static func validate(_ w: Int, _ h: Int) throws {
        guard w > 0, h > 0, w <= limit / 3 / h else {
            throw Failure("Кадр больше 128 МиБ в RGB. Открой TIFF без сжатия или с LZW через ⇧⌘L или уменьши размер.")
        }
    }

    static func inspect(_ url: URL) throws -> (CGImageSource, Int, Int, Double) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            throw Failure("Не удалось прочитать изображение. Выбери TIFF, JPEG, HEIC или PNG.")
        }
        try validate(w, h)
        return (src, w, h, (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72)
    }

    static func load(_ url: URL) throws -> Frame {
        let (src, w, h, dpi) = try inspect(url)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw Failure("Не удалось декодировать изображение")
        }
        return Frame(image: cg, dpi: dpi)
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
        else { throw Failure("Некорректный размер результата обработки") }
        return Frame(image: cg, dpi: dpi)
    }

    static func checkSpace(bytes: Int, available: Int?) throws {
        if let available, available < bytes { throw Failure("На диске недостаточно места") }
    }

    func save(_ url: URL, format: PhotoFormat = .png) throws {
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("Файл уже существует. Выбери другое имя.")
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else {
            throw Failure("Не удалось создать \(format.rawValue)")
        }
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if format == .jpeg { properties[kCGImageDestinationLossyCompressionQuality] = 0.94 }
        if format == .tiff { properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("Не удалось записать \(format.rawValue)") }
        let folder = url.deletingLastPathComponent()
        let capacity = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        try Self.checkSpace(bytes: data.length, available: capacity)
        let tmp = folder.appendingPathComponent(".\(UUID().uuidString)." + format.fileExtension)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try (data as Data).write(to: tmp, options: .withoutOverwriting)
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
