import AppKit
import Vision

extension Frame {
    static func fromRGB(_ pixels: Data, width: Int, height: Int, dpi: Double) throws -> Frame {
        try validate(width, height)
        guard pixels.count == width*height*3, let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24,
                                  bytesPerRow: width*3, space: space, bitmapInfo: [], provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw Failure("Некорректный размер цветного кадра") }
        return Frame(image: image, dpi: dpi)
    }
}

extension ImageProcessor {
    func tidy(_ source: Frame, batch: Bool) throws -> Frame {
        var rgb = try source.rgb(job)
        let gray = try filterRGB(rgb, source: source, steps: [.dust, .bleed], threshold: nil, batch: batch)
        let w = source.w, h = source.h
        try gray.withUnsafeBytes { bytes in
            let p = bytes.bindMemory(to: UInt8.self)
            // Закрашиваем только узкую сплошную полосу от края до светлой бумаги.
            func edge(_ start: Int, _ step: Int, _ stride: Int, _ width: Int, _ depth: Int) throws -> Int {
                guard width >= 32 else { return 0 }
                for d in 0...depth/20 {
                    try job.check()
                    var black = 0, white = 0
                    for i in 0..<width {
                        let v = p[start + d*step + i*stride]
                        if v <= 48 { black += 1 }
                        if v >= 185 { white += 1 }
                    }
                    if black*10 < width*9 { return white*4 >= width*3 ? d : 0 }
                }
                return 0
            }
            let left = try edge(0, 1, w, h, w)
            let right = try w - edge(w-1, -1, w, h, w)
            let top = try edge(0, w, 1, w, h)
            let bottom = try h - edge((h-1)*w, -w, 1, w, h)
            try rgb.withUnsafeMutableBytes { raw in
                let pixels = raw.bindMemory(to: UInt8.self)
                for i in p.indices {
                    if i % 32768 == 0 { try job.check() }
                    let j = 3*i
                    let r = Int(pixels[j]), g = Int(pixels[j+1]), b = Int(pixels[j+2])
                    guard max(r,g,b) - min(r,g,b) <= 8 else { continue }
                    let x = i%w, y = i/w
                    let border = x < left || x >= right || y < top || y >= bottom
                    let delta = Int(p[i]) - ((77*r + 150*g + 29*b) >> 8)
                    guard border || delta > 0 else { continue }
                    for k in j...j+2 {
                        pixels[k] = border ? 255 : UInt8(clamping: Int(pixels[k]) + delta)
                    }
                }
            }
        }
        try job.check()
        return try Frame.fromRGB(rgb, width: w, height: h, dpi: source.dpi)
    }
}

struct PageReview: Identifiable {
    let id: UUID
    let preview: Frame
    let kind: String
    let soft: Bool
    let turns: Int?
    let duplicates: [String]

    // Относительная разница миниатюр. Пустая бумага не считается дублем.
    private static func signature(_ frame: Frame, _ job: ScanRequest) throws -> [Int] {
        let thumb = try Edits().apply(to: frame, maxSide: 128)
        return try thumb.rgb(job).map { max(0, 240-Int($0)) }
    }

    private static func orientation(_ frame: Frame, job: ScanRequest) throws -> Int? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        let handler = VNImageRequestHandler(cgImage: frame.image, orientation: .up)
        do {
            try job.withCancellation({ request.cancel() }) { try handler.perform([request]) }
        } catch {
            try job.check()
            return nil
        }
        // Vision читает и перевёрнутую строку. Направление задаёт её верхняя грань.
        var scores = [Double](repeating: 0, count: 4)
        for line in request.results ?? [] {
            guard let text = line.topCandidates(1).first, text.confidence >= 0.5 else { continue }
            let dx = (line.topRight.x - line.topLeft.x)*CGFloat(frame.w)
            let dy = (line.topRight.y - line.topLeft.y)*CGFloat(frame.h)
            guard max(abs(dx),abs(dy)) > 2*min(abs(dx),abs(dy)) else { continue }
            let turns = abs(dx) > abs(dy) ? (dx > 0 ? 0 : 2) : (dy > 0 ? 1 : 3)
            let letters = text.string.filter { $0.isLetter }.count
            if letters >= 3 { scores[turns] += Double(letters)*Double(text.confidence) }
        }
        let sorted = scores.sorted(by: >)
        guard sorted[0] >= 10, sorted[0] > sorted[1]*1.3 else { return nil }
        return scores.firstIndex(of: sorted[0])
    }

    static func inspect(_ tab: ScanTab, tabs: [ScanTab], job: ScanRequest) throws -> PageReview {
        try job.check()
        let source = try tab.readSource()
        let preview = try Edits().apply(to: source, maxSide: 1280)
        let data = try preview.rgb(job)
        let n = preview.w*preview.h
        var colored = 0, ink = 0, edges = 0, strong = 0
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0..<n {
                let j = i*3
                let r = Int(p[j]), g = Int(p[j+1]), b = Int(p[j+2])
                if max(r,g,b)-min(r,g,b) >= 24 { colored += 1 }
                if g < 185 { ink += 1 }
                guard i >= preview.w, i % preview.w != 0 else { continue }
                let delta = max(abs(g-Int(p[j-2])), abs(g-Int(p[j-3*preview.w+1])))
                if delta >= 8 { edges += 1 }
                if delta >= 64 { strong += 1 }
            }
        }
        let kind = colored >= max(6, n/10000) ? "Цветной лист" :
            (ink > n/2 ? "Полутона" : (ink > 0 ? "Текст или графика" : "Светлый лист"))
        let soft = edges >= max(32, n/500) && strong*20 < edges
        let sample = try signature(source, job)
        let total = sample.reduce(0,+)
        var matches = [String]()
        if total > sample.count {
            for other in tabs where other.id != tab.id {
                try job.check()
                let candidate = try other.readSource()
                guard abs(Double(candidate.w)/Double(candidate.h) /
                          (Double(source.w)/Double(source.h)) - 1) < 0.01 else { continue }
                let copy = try signature(candidate, job)
                guard sample.count == copy.count else { continue }
                let diff = zip(sample, copy).reduce(0) { $0 + abs($1.0 - $1.1) }
                if diff*10 <= total { matches.append(other.title) }
            }
        }
        let turns = ink > 0 && edges > 32 ? try orientation(preview, job: job) : nil
        try job.check()
        return PageReview(id: tab.id, preview: preview, kind: kind, soft: soft, turns: turns, duplicates: matches)
    }
}

extension Workspace {
    func reviewPage() {
        guard let tab = active, task == nil, !cropping, !showingBed else { return }
        let job = ScanRequest()
        request = job
        task = "Проверка листа на Mac…"
        let others = tabs
        queue.async {
            let result = Result { try PageReview.inspect(tab, tabs: others, job: job) }
            DispatchQueue.main.async {
                self.request = nil
                self.task = nil
                do {
                    try job.check()
                    guard self.activeID == tab.id else { return }
                    self.review = try result.get()
                } catch { self.report(error) }
            }
        }
    }
}
