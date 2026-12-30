import Foundation

// В автономном режиме пиксели остаются в процессе приложения.
// Основной режим и протокол сервера не меняются.
struct ImageProcessor {
    let backend: Backend?
    let jobs: UInt8
    let job: ScanRequest

    func analyze(_ frame: Frame, mode: ScanRequest.Analysis) throws -> [Int] {
        guard max(frame.w, frame.h) <= 1600 else { throw Failure("Превью больше 1600 пикселей") }
        let rgb = try frame.rgb(job)
        if let backend {
            let bytes = try job.process(rgb, width: frame.w, height: frame.h, jobs: jobs, threshold: nil,
                                        median: false, session: backend.start(job), analysis: mode)
            return bytes.withUnsafeBytes { raw in
                (0..<(bytes.count / 4)).map { Int(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self)) }
            }
        }
        let native = Native(w: frame.w, h: frame.h, job: job)
        let pixels = try native.gray(rgb)
        switch mode {
        case .fold: return try native.fold(pixels)
        case .bounds: return try native.bounds(pixels)
        case .deskew: return [try native.slope(pixels), 0, 0, 0]
        case .page:
            let counts = try native.bins(pixels)
            let blank = counts.prefix(190).reduce(0,+)*10000 <= pixels.count &&
                        counts.prefix(235).reduce(0,+)*100 <= pixels.count
            return try native.bounds(pixels) + [native.slope(pixels), blank ? 1 : 0]
        case .histogram:
            let counts = try native.bins(pixels)
            let (cut, suggestion) = native.otsu(counts, suggest: true)
            return counts + [cut, suggestion]
        case .photos, .rgb: throw Failure("Выбери FASM для автоматического анализа фотографий")
        }
    }

    func apply(_ source: Frame, steps: [FilterStep], threshold: UInt8?, batch: Bool = false) throws -> Frame {
        let bytes = try filterRGB(source.rgb(job), source: source, steps: steps, threshold: threshold, batch: batch)
        return try source.grayscale(bytes)
    }

    func filterRGB(_ rgb: Data, source: Frame, steps: [FilterStep], threshold: UInt8?, batch: Bool) throws -> Data {
        if let backend {
            let bytes = try job.process(rgb, width: source.w, height: source.h, jobs: jobs, threshold: threshold,
                                        median: false, session: backend.start(job),
                                        pipeline: steps.isEmpty && !batch ? nil : steps, batch: batch)
            return bytes
        }
        let native = Native(w: source.w, h: source.h, job: job)
        var pixels = try native.gray(rgb)
        for step in steps {
            try job.check()
            pixels = try native.filter(step, pixels, threshold: threshold)
        }
        try job.check()
        return Data(pixels)
    }
}

private struct Native {
    let w, h: Int
    let job: ScanRequest

    func gray(_ rgb: Data) throws -> [UInt8] {
        var result = [UInt8](repeating: 0, count: w*h)
        try rgb.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: UInt8.self)
            for i in result.indices {
                if i % 65536 == 0 { try job.check() }
                let j = i*3
                let value = Int(src[j])*77 + Int(src[j+1])*150 + Int(src[j+2])*29
                result[i] = UInt8(value >> 8)
            }
        }
        return result
    }

    func bins(_ p: [UInt8]) throws -> [Int] {
        var counts = [Int](repeating: 0, count: 256)
        for i in p.indices {
            if i % 65536 == 0 { try job.check() }
            counts[Int(p[i])] += 1
        }
        return counts
    }

    // Та же точность, что в histogram.asm. Сравнение по трём словам от старшего к младшему.
    private func product(_ delta: UInt64, _ weight: UInt64) -> (UInt64, UInt64, UInt64) {
        product(delta.multipliedFullWidth(by: delta), weight)
    }

    private func product(_ square: (high: UInt64, low: UInt64), _ weight: UInt64) -> (UInt64, UInt64, UInt64) {
        let lo = square.low.multipliedFullWidth(by: weight)
        let hi = square.high.multipliedFullWidth(by: weight)
        let (middle, carry) = hi.low.addingReportingOverflow(lo.high)
        return (hi.high + (carry ? 1 : 0), middle, lo.low)
    }

    func otsu(_ counts: [Int], suggest: Bool = false) -> (Int, Int) {
        let n = w*h
        let total = counts.indices.reduce(0) { $0 + $1*counts[$1] }
        var best: UInt64 = 0, weight: UInt64 = 1
        var cut = 128, dark = 0, sum = 0, selected = 0, ink = 0
        for i in counts.indices where counts[i] != 0 {
            dark += counts[i]
            sum += i*counts[i]
            if dark == n { break }
            let delta = UInt64(total*dark - sum*n), current = UInt64(dark*(n-dark))
            if product(delta, weight) > product(best, current) {
                best = delta
                weight = current
                cut = i+1
                selected = dark
                ink = sum
            }
        }
        // Полный кадр требует двух слов для дисперсии и трёх для сравнения.
        guard suggest, min(selected, n-selected)*1000 > n else { return (cut, 0) }
        let squares = counts.indices.reduce(0) { $0 + $1*$1*counts[$1] }
        let a = UInt64(squares).multipliedFullWidth(by: UInt64(n))
        let b = UInt64(total).multipliedFullWidth(by: UInt64(total))
        let (low, borrow) = a.low.subtractingReportingOverflow(b.low)
        let high = a.high - b.high - (borrow ? 1 : 0)
        guard high > 0 || low >= UInt64(9*n*n) else { return (cut, 0) }
        if product(best, 10) >= product((high, low), 9*weight) {
            return (cut, 14)
        }
        return (cut, selected*3 < n && total-ink > 175*(n-selected) ? 16 : 15)
    }

    func bounds(_ p: [UInt8]) throws -> [Int] {
        let corners = [p[0],p[w-1],p[p.count-w],p[p.count-1]].sorted()
        let bg = (Int(corners[1])+Int(corners[2]))/2
        var col = [Int](repeating: 0, count: w)
        var box = [w,h,0,0]
        for y in 0..<h {
            try job.check()
            var count = 0
            for x in 0..<w where abs(Int(p[y*w+x])-bg) >= 18 {
                col[x] += 1
                count += 1
            }
            if count >= 2 && count*50 >= w { box[1] = min(box[1], y); box[3] = y+1 }
        }
        for x in col.indices where col[x] >= 2 && col[x]*50 >= h {
            box[0] = min(box[0], x)
            box[2] = x+1
        }
        return box
    }

    func fold(_ p: [UInt8]) throws -> [Int] {
        guard min(w,h) >= 32 else { return [w/2,0,0,0] }
        let range = w/3..<(w-w/3)
        var shade = [Int](repeating: 0, count: w)
        var peak = range.lowerBound
        for x in range {
            try job.check()
            var counts = [Int](repeating: 0, count: 256)
            for y in 0..<h { counts[Int(p[y*w+x])] += 1 }
            var n = (h+3)/4
            for v in (0...255).reversed() {
                n -= counts[v]
                if n <= 0 { shade[x] = 255-v; break }
            }
            if shade[x] > shade[peak] { peak = x }
        }
        let contrast = shade[peak] - shade.reduce(0,+)/range.count
        guard contrast >= 24 else { return [w/2,contrast,0,0] }
        var a = peak, b = peak+1
        while range.contains(a-1) && shade[a-1] >= shade[peak]-6 { a -= 1 }
        while range.contains(b) && shade[b] >= shade[peak]-6 { b += 1 }
        return [(a+b)/2,contrast,0,0]
    }

    func slope(_ p: [UInt8]) throws -> Int {
        var points = [(Int,Int)]()
        rows: for y in 1..<h {
            for x in stride(from: 0, to: w, by: w/512+1) {
                let i = y*w+x
                if abs(Int(p[i])-Int(p[i-w])) >= 32 { points.append((x,y)) }
                if points.count == 32768 { break rows }
            }
        }
        guard points.count >= 32 else { return 0 }
        var best = 0, angle = 0, zero = 0
        for k in -90...90 {
            try job.check()
            var counts = [Int](repeating: 0, count: 2240)
            var score = 0
            for (x,y) in points {
                let row = y - ((k*x+256) >> 9) + 320
                score += counts[row]
                counts[row] += 1
            }
            if k == 0 { zero = score }
            if score > best { best = score; angle = k }
        }
        return best > zero+zero/8 && best >= points.count ? angle : 0
    }

    func filter(_ step: FilterStep, _ p: [UInt8], threshold: UInt8?) throws -> [UInt8] {
        if step == .automatic {
            let code = otsu(try bins(p), suggest: true).1
            guard let choice = FilterStep(rawValue: UInt8(code)), choice != .automatic else { return p }
            return try filter(choice, p, threshold: nil)
        }
        var out = p
        var cut = Int(threshold ?? 128), low = 0, high = 255
        if step == .otsu { cut = otsu(try bins(p)).0 }
        if step == .contrast {
            let counts = try bins(p)
            low = counts.firstIndex(where: { $0 != 0 }) ?? 0
            high = counts.lastIndex(where: { $0 != 0 }) ?? 255
            if low == high { return p }
        }
        var window = [Int](repeating: 0, count: 9)
        for y in 0..<h {
            var sum = 0, squares = 0
            let top = max(0,y-7), bottom = min(h,y+8)
            for x in 0..<w {
                let i = y*w+x
                if i % 16384 == 0 { try job.check() }
                let v = Int(p[i])
                switch step {
                case .otsu, .binary: out[i] = v >= cut ? 255 : 0
                case .contrast: out[i] = UInt8(255*(v-low)/(high-low))
                case .invert: out[i] = 255-p[i]
                case .clean:
                    var white = v
                    for d in [3,8,16] {
                        if x >= d { white = max(white, Int(p[i-d])) }
                        if x+d < w { white = max(white, Int(p[i+d])) }
                        if y >= d { white = max(white, Int(p[i-w*d])) }
                        if y+d < h { white = max(white, Int(p[i+w*d])) }
                    }
                    out[i] = UInt8(clamping: v*255/max(144,white-12))
                case .sauvola:
                    // Ведём суммы окна 15×15 без копии всего изображения в Int.
                    for row in top..<bottom {
                        if x >= 8 {
                            let old = Int(p[row*w+x-8])
                            sum -= old
                            squares -= old*old
                        }
                        if x == 0 || x+7 < w {
                            for col in (x == 0 ? 0 : x+7)..<min(w,x+8) {
                                let next = Int(p[row*w+col])
                                sum += next
                                squares += next*next
                            }
                        }
                    }
                    let n = Double((bottom-top)*(min(w,x+8)-max(0,x-7)))
                    let mean = Double(sum)/n
                    let sd = sqrt(max(0, Double(squares)/n - mean*mean))
                    out[i] = Double(v) >= mean*(1+0.2*(sd/128-1)) ? 255 : 0
                default:
                    guard x > 0, x+1 < w, y > 0, y+1 < h else { continue }
                    let a = Int(p[i-w-1]), b = Int(p[i-w]), c = Int(p[i-w+1])
                    let d = Int(p[i-1]), f = Int(p[i+1])
                    let g = Int(p[i+w-1]), j = Int(p[i+w]), k = Int(p[i+w+1])
                    let value: Int
                    switch step {
                    case .dust:
                        let low = min(a,b,c,d,f,g,j,k)
                        value = v <= 96 && low >= 220 ? low : v
                    case .bleed:
                        let spread = max(a,b,c,d,v,f,g,j,k) - min(a,b,c,d,v,f,g,j,k)
                        value = (185..<240).contains(v) && spread <= 12 ? v + (255-v)/4 : v
                    case .sharpen: value = 5*v-b-d-f-j
                    case .gaussian: value = (a+c+g+k+2*(b+d+f+j)+4*v)/16
                    case .sobel: value = abs(c+2*f+k-a-2*d-g) + abs(g+2*j+k-a-2*b-c)
                    case .thicken: value = min(a,b,c,d,v,f,g,j,k)
                    case .thin: value = max(a,b,c,d,v,f,g,j,k)
                    case .median:
                        window[0] = a; window[1] = b; window[2] = c
                        window[3] = d; window[4] = v; window[5] = f
                        window[6] = g; window[7] = j; window[8] = k
                        window.sort()
                        value = window[4]
                    default: throw Failure("Неизвестный фильтр")
                    }
                    out[i] = UInt8(clamping: value)
                }
            }
        }
        return out
    }
}

extension ImageProcessor {
    func strip(_ rgb: Data, width w: Int, height h: Int, bits: Int, step: FilterStep?) throws -> Data {
        guard bits == 8 || (bits == 16 && step == nil), w > 0, h > 0, w <= limit/3/(bits/8)/h,
              rgb.count == w*h*3*(bits/8) else { throw Failure("Некорректная полоса RGB") }
        try job.check()
        if let backend {
            return try job.process(rgb, width: w, height: h, jobs: jobs, threshold: nil, median: false,
                                   session: backend.start(job), pipeline: step.map { [$0] }, wide: bits == 16)
        }
        let native = Native(w: w, h: h, job: job)
        if bits == 8 {
            let pixels = try native.gray(rgb)
            if let step { return try Data(native.filter(step, pixels, threshold: nil)) }
            return Data(pixels)
        }
        var result = Data(count: w*h*2)
        try rgb.withUnsafeBytes { src in
            try result.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                for i in 0..<w*h {
                    if i%16384 == 0 { try job.check() }
                    let j = i*6
                    let r = Int(src.loadUnaligned(fromByteOffset: j, as: UInt16.self).littleEndian)
                    let g = Int(src.loadUnaligned(fromByteOffset: j+2, as: UInt16.self).littleEndian)
                    let b = Int(src.loadUnaligned(fromByteOffset: j+4, as: UInt16.self).littleEndian)
                    let v = UInt16((77*r+150*g+29*b) >> 8)
                    dst.storeBytes(of: v.littleEndian, toByteOffset: i*2, as: UInt16.self)
                }
            }
        }
        return result
    }
}
