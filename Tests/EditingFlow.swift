import Foundation
import CoreGraphics

@main
struct EditingFlow {
    static func main() throws {
        let data = Data([255,0,0,255, 0,255,0,255, 0,0,255,255, 0,0,0,255, 255,255,255,255, 128,128,128,255])
        let cg = CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: CGDataProvider(data: data as CFData)!, decode: nil,
                         shouldInterpolate: false, intent: .defaultIntent)!
        let source = Frame(image: cg, dpi: 300)
        var edits = Edits()
        edits.trim(CGRect(x: 0, y: 0, width: 2.0/3, height: 0.5))
        let cropped = try edits.apply(to: source)
        let pixels = try cropped.rgb(ScanRequest())
        precondition(cropped.w == 2 && cropped.h == 1 && pixels == Data([255,0,0,0,255,0]))
        edits.rotate(right: true)
        let rotated = try edits.apply(to: source)
        let actual = try rotated.rgb(ScanRequest())
        precondition(rotated.w == 1 && rotated.h == 2 && rotated.dpi == 300 && actual == pixels)
        edits.rotate(right: false)
        let restored = try edits.apply(to: source).rgb(ScanRequest())
        precondition(restored == pixels && source.w == 3 && source.h == 2)
        print("Crop, rotation and original OK")
    }
}
