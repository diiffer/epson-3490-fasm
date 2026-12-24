import Foundation
import ImageIO

// Приводим TIFF сканера к RGB8 без альфа-канала и отступов строк.
func convert(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                      CGBitmapInfo.byteOrder32Big.rawValue),
          let data = context.data else {
        throw CocoaError(.fileReadCorruptFile)
    }

    let w = image.width
    let h = image.height
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var ppm = Data("P6\n\(w) \(h)\n255\n".utf8)
    ppm.reserveCapacity(ppm.count + w * h * 3)
    var row = [UInt8](repeating: 0, count: w * 3)
    for y in 0..<h {
        let rgb = data.advanced(by: y * context.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        for x in 0..<w {
            row[3*x] = rgb[4*x]
            row[3*x+1] = rgb[4*x+1]
            row[3*x+2] = rgb[4*x+2]
        }
        ppm.append(contentsOf: row)
    }
    let output = url.deletingPathExtension().appendingPathExtension("ppm")
    try ppm.write(to: output, options: .withoutOverwriting)
    print(output.path, w, h)
}

guard CommandLine.arguments.count == 2 else {
    print("Usage: to-ppm scan.tiff")
    exit(1)
}
do {
    try convert(URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
    print(error.localizedDescription)
    exit(1)
}
