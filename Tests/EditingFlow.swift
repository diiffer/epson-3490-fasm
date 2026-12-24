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
        edits.color.saturation = -100
        let monochrome = try edits.apply(to: source).rgb(ScanRequest())
        precondition(monochrome[0] == monochrome[1] && monochrome[1] == monochrome[2])
        edits = Edits()
        edits.color.warmth = 80
        let warm = try edits.apply(to: source).rgb(ScanRequest())
        precondition(warm[15] > warm[17])
        edits.color = ColorSettings(brightness: 20, contrast: 10)
        let brighter = try edits.apply(to: source).rgb(ScanRequest())
        precondition(brighter[15] > 128)
        let small = try Edits().apply(to: source, maxSide: 2)
        precondition(small.w == 2 && small.h <= 2)
        for sign in [-1, 1] {
            var line = Data(repeating: 255, count: 240*120)
            for x in 10..<230 {
                let y = 60 + sign * ((x-120) / 16)
                for dy in -2...2 { line[(y+dy)*240+x] = 0 }
            }
            let image = CGImage(width: 240, height: 120, bitsPerComponent: 8, bitsPerPixel: 8,
                                bytesPerRow: 240, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                                provider: CGDataProvider(data: line as CFData)!, decode: nil,
                                shouldInterpolate: false, intent: .defaultIntent)!
            let fixed = try Edits(angle: atan(Double(sign)/16)).apply(to: Frame(image: image, dpi: 300))
            let rgb = try fixed.rgb(ScanRequest())
            precondition(fixed.w == 240 && fixed.h == 120 && fixed.dpi == 300)
            for x in 20..<220 { precondition(rgb[(60*240+x)*3] < 80) }
        }
        print("Crop, rotation, color, deskew and preview OK")
    }
}
