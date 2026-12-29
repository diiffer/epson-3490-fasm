import CoreImage
import Foundation

struct ColorSettings: Equatable, Codable {
    var brightness = 0.0
    var contrast = 0.0
    var saturation = 0.0
    var warmth = 0.0

    func apply(to source: CIImage) -> CIImage {
        guard self != ColorSettings() else { return source }
        var image = source
        if warmth != 0 {
            let t = CGFloat(warmth) / 400
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + t, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - t, w: 0)
            ])
        }
        return image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness / 400,
            kCIInputContrastKey: 1 + contrast / 100,
            kCIInputSaturationKey: 1 + saturation / 100
        ])
    }
}

// Координаты выделения отсчитываются от левого верхнего угла.
struct Edits: Equatable, Codable {
    var color = ColorSettings()
    var turns = 0
    var angle = 0.0
    var crop: CGRect?

    mutating func rotate(right: Bool) {
        turns = (turns + (right ? 1 : 3)) % 4
        if let r = crop {
            crop = CGRect(x: right ? 1 - r.maxY : r.minY,
                          y: right ? r.minX : 1 - r.maxX, width: r.height, height: r.width)
        }
    }

    mutating func trim(_ rect: CGRect) {
        let r = crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        crop = CGRect(x: r.minX + rect.minX * r.width, y: r.minY + rect.minY * r.height,
                      width: r.width * rect.width, height: r.height * rect.height)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    func apply(to source: Frame, maxSide: CGFloat? = nil) throws -> Frame {
        if self == Edits() && maxSide == nil { return source }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        var image = CIImage(cgImage: source.image).oriented(orientations[turns])
        if angle != 0 {
            let frame = image.extent
            let transform = CGAffineTransform(translationX: frame.midX, y: frame.midY)
                .rotated(by: angle).translatedBy(x: -frame.midX, y: -frame.midY)
            image = image.transformed(by: transform)
                .composited(over: CIImage(color: .white)).cropped(to: frame)
        }
        if let crop {
            let size = image.extent.size
            let x = (crop.minX * size.width).rounded()
            let y = ((1 - crop.maxY) * size.height).rounded()
            let rect = CGRect(x: x, y: y, width: (crop.maxX * size.width).rounded() - x,
                              height: ((1 - crop.minY) * size.height).rounded() - y)
            guard rect.width >= 1 && rect.height >= 1 else { throw Failure("Выдели хотя бы один пиксель") }
            image = image.cropped(to: rect)
        }
        if let maxSide {
            let side = max(image.extent.width, image.extent.height)
            if side > maxSide {
                let scale = maxSide / side
                image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        }
        image = color.apply(to: image)
        guard let result = Self.context.createCGImage(image, from: image.extent) else {
            throw Failure("Не удалось применить правки")
        }
        return Frame(image: result, dpi: source.dpi)
    }
}
