import Foundation
import CoreGraphics

enum StudioAction: String, CaseIterable {
    case palette = "Палитра команд"
    case ruler = "Линейки и цвет пикселя"
    case review = "Проверить лист"
    case book = "Разделить разворот"
    case queue = "Показать или скрыть очередь"
    case scan = "Вкладка сканера"
    case pdf = "Вкладка PDF"
    case open = "Открыть файл"
    case fit = "Вписать снимок"
    case reset = "Сбросить размеры панелей"

    static let customizable: [Self] = [.palette,.ruler,.review,.book]

    static func matches(_ text: String) -> [Self] {
        let terms = text.split(whereSeparator: \.isWhitespace)
        return allCases.filter { action in
            action != .palette && terms.allSatisfy { action.rawValue.localizedCaseInsensitiveContains(String($0)) }
        }
    }
}

struct StudioOptions: Codable {
    static let key = "scanline.layout"
    static let keys = ["K","U","B","G","J","E","Y","I"]
    var sidebar = 276.0
    var queue = 194.0
    var rulers = false
    var shortcuts = ["K","U","G","B"]

    func width(_ total: CGFloat) -> CGFloat { min(max(276,sidebar), max(276,min(414,total-670))) }
    func height(_ total: CGFloat) -> CGFloat { min(max(152,queue), max(152,min(410,total-390))) }

    func key(for command: StudioAction) -> String? {
        guard let i = StudioAction.customizable.firstIndex(of: command) else { return nil }
        return shortcuts[i]
    }

    mutating func assign(_ value: String, to command: StudioAction) {
        guard let i = StudioAction.customizable.firstIndex(of: command), Self.keys.contains(value) else { return }
        if let j = shortcuts.firstIndex(of: value) { shortcuts.swapAt(i,j) }
        else { shortcuts[i] = value }
    }

    static func read(_ settings: UserDefaults) -> Self {
        guard let data = settings.data(forKey: key), let layout = try? JSONDecoder().decode(Self.self, from: data),
              layout.shortcuts.count == StudioAction.customizable.count,
              Set(layout.shortcuts).count == layout.shortcuts.count,
              layout.shortcuts.allSatisfy(keys.contains) else { return Self() }
        return layout
    }
}

struct PixelSample: Equatable {
    let x,y: Int
    let r,g,b: UInt8
    var hex: String { String(format: "#%02X%02X%02X", r,g,b) }

    static func read(_ frame: Frame, point: CGPoint, size: CGSize) -> Self? {
        guard size.width > 0, size.height > 0, point.x >= 0, point.x < size.width,
              point.y >= 0, point.y < size.height else { return nil }
        let x = min(frame.w-1,Int(point.x/size.width*CGFloat(frame.w)))
        let y = min(frame.h-1,Int(point.y/size.height*CGFloat(frame.h)))
        guard let pixel = frame.image.cropping(to: CGRect(x:x,y:y,width:1,height:1)),
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                                  space:color,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue |
                                    CGBitmapInfo.byteOrder32Big.rawValue),
              let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let box = CGRect(x:0,y:0,width:1,height:1)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.fill(box)
        ctx.draw(pixel,in:box)
        return Self(x:x,y:y,r:p[0],g:p[1],b:p[2])
    }
}

extension Workspace {
    func canRun(_ action: StudioAction) -> Bool {
        guard task == nil, !batchActive, !projectBusy, !cropping, !pdfCropping else { return false }
        switch action {
        case .book, .review: return !showPages && !showingBed && active != nil
        case .fit: return !showPages && visible != nil
        case .queue, .ruler: return !showPages
        default: return true
        }
    }

    func perform(_ action: StudioAction) {
        guard canRun(action) else { return }
        switch action {
        case .palette: showPalette = true
        case .scan: showPages = false
        case .pdf: showPages = true
        case .open:
            if showPages { openPDF() }
            else { open() }
        case .queue: showBatch.toggle()
        case .fit: zoom = 1
        case .book: findBook()
        case .review: reviewPage()
        case .ruler: layout.rulers.toggle()
        case .reset: layout.sidebar = 276; layout.queue = 194
        }
    }
}
