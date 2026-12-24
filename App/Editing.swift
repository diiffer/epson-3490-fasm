import CoreImage
import Foundation

// Координаты выделения отсчитываются от левого верхнего угла.
struct Edits: Equatable {
    var turns = 0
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

    func apply(to source: Frame) throws -> Frame {
        if self == Edits() { return source }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        var image = CIImage(cgImage: source.image).oriented(orientations[turns])
        if let crop {
            let size = image.extent.size
            let x = (crop.minX * size.width).rounded()
            let y = ((1 - crop.maxY) * size.height).rounded()
            let rect = CGRect(x: x, y: y, width: (crop.maxX * size.width).rounded() - x,
                              height: ((1 - crop.minY) * size.height).rounded() - y)
            guard rect.width >= 1 && rect.height >= 1 else { throw Failure("Выдели хотя бы один пиксель") }
            image = image.cropped(to: rect)
        }
        guard let result = Self.context.createCGImage(image, from: image.extent) else {
            throw Failure("Не удалось применить правки")
        }
        return Frame(image: result, dpi: source.dpi)
    }
}
