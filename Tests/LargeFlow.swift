import AppKit

@main
struct LargeFlow {
    // Одна полоса как у Epson. Явные коды дают проверить и повреждённые потоки.
    static func compressed(_ codes: [Int], w: Int, bits: Int, predictor: Int = 1) throws -> Data {
        let spec = TIFFOutput(w: w, h: 1, bits: bits, channels: 3, xDPI: 300, yDPI: 300, forceBig: false)
        var file = try spec.header()
        var bytes = Data(count: (codes.count*9+7)/8)
        for (i,code) in codes.enumerated() {
            for j in 0..<9 {
                let bit = 9*i+j
                bytes[bit/8] |= UInt8((code >> (8-j)) & 1) << (7-bit%8)
            }
        }
        // Сжатие, длина полосы, Predictor вместо необязательной единицы разрешения.
        func put(_ at: Int, _ value: Int) {
            file[at] = UInt8(truncatingIfNeeded: value)
            file[at+1] = UInt8(value >> 8)
        }
        put(10+3*12+8,5)
        put(10+8*12+8,bytes.count)
        put(10+12*12,317)
        put(10+12*12+8,predictor)
        file.append(bytes)
        return file
    }

    static func checkLZW() throws {
        let job = ScanRequest()
        func decode(_ codes: [Int], bits: Int = 8, predictor: Int = 1) throws -> Data {
            let bytes = try compressed(codes,w: 2,bits: bits,predictor: predictor)
            return try TIFFSource(data: bytes).strip(0..<1,rgb: false,job: job)
        }
        let rgb16 = [256, 255,1, 0,128, 255,255, 1,0, 1,1, 1,0, 257]
        let restored = try decode(rgb16, bits: 16, predictor: 2)
        precondition(restored == Data([255,1,0,128,255,255,0,2,1,129,0,0]))
        let copied = try decode(rgb16, bits: 16)
        precondition(copied == Data(rgb16.dropFirst().dropLast().map { UInt8($0) }))
        let repeated = try decode([256,42,258,259,257])
        precondition(repeated == Data(repeating:42,count:6))
        let reset = try decode([256,240,1,12,256,20,255,1,257],predictor:2)
        precondition(reset == Data([240,1,12,4,0,13]))
        for broken in [[256,257],[256,258,257],[256,42,259,257],[256,42,258,259],
                       [256,42,258,259,1,257],[256,42,258,256,258,257],[42,258,259,257]] {
            do { _ = try decode(broken); fatalError("Invalid LZW") } catch is Failure {}
        }
        let stop = ScanRequest()
        stop.cancel()
        let input = try compressed(rgb16,w:2,bits:16)
        do { _ = try TIFFSource(data:input).preview(stop); fatalError("LZW cancel") }
        catch is CancellationError {}

        // Независимый кодировщик ImageIO. Шум заставляет словарь перейти с 9 на 10–12 бит.
        let w = 1301, h = 47
        var state: UInt32 = 3490
        var data = Data(count: w*h*3)
        for i in data.indices {
            state = state &* 1664525 &+ 1013904223
            data[i] = UInt8(state >> 24)
        }
        let frame = try Frame.fromRGB(data,width:w,height:h,dpi:300)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".tiff")
        defer { try? FileManager.default.removeItem(at:url) }
        try frame.save(url,format:.tiff)
        let page = try LargePage.open(url,job:job)
        let pixels = try page.source.strip(1..<h-1,rgb:true,job:job)
        precondition(pixels == data.subdata(in: w*3..<(h-1)*w*3))
        print("TIFF LZW: RGB16 low bits, predictors, dictionary, malformed streams, cancellation and ImageIO OK")
    }

    static func fixture(_ target: URL) throws {
        let w = 6000, h = 7500
        let spec = TIFFOutput(w: w, h: h, bits: 8, channels: 3, xDPI: 600, yDPI: 600, forceBig: false)
        try spec.header().write(to: target, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: target)
        defer { try? file.close() }
        try file.seekToEnd()
        let rows = 16*1024*1024/(3*w)
        for y in stride(from: 0, to: h, by: rows) {
            var block = Data(repeating: 248, count: min(rows,h-y)*3*w)
            if y != 0 { for c in 0...2 { block[3*60+c] = 15 } }
            if y+rows < h { for c in 0...2 { block[((rows-1)*w+30)*3+c] = 15 } }
            try file.write(contentsOf: block)
        }
    }

    @MainActor static func main() throws {
        setbuf(stdout, nil)
        try checkLZW()
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let offline = CommandLine.arguments.contains("--offline")
        let m = Workspace(defaults: defaults, offline: offline)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { m.shutdown(); defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: dir) }
        func wait() {
            let end = Date().addingTimeInterval(180)
            while m.task != nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(m.task == nil && m.error == nil, m.error ?? "Timeout")
        }
        let job = ScanRequest()
        let processor = ImageProcessor(backend: offline ? nil : m.backend, jobs: 4, job: job)
        let input = dir.appendingPathComponent("large.tiff")
        try fixture(input)
        let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        precondition(size > limit)
        m.load([input])
        wait()
        let page = m.largePage!
        precondition(max(page.preview.w,page.preview.h) <= 1200 && page.source.w == 6000)
        let result = dir.appendingPathComponent("filtered.tif")
        m.exportLarge(page, to: result, mode: .dust, big: false)
        wait()
        let filtered = try TIFFSource(data: Data(contentsOf: result, options: .alwaysMapped))
        precondition(filtered.channels == 1 && filtered.h == 7500 && filtered.xDPI == 600)
        for start in stride(from: 0, to: 7500, by: 500) {
            let rows = try filtered.strip(start..<start+500, rgb: false, job: job)
            precondition(rows.allSatisfy { $0 == 248 }, "Seam after \(start)")
        }
        guard let src = CGImageSourceCreateWithURL(result as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              props[kCGImagePropertyPixelWidth] as? Int == 6000 else { fatalError("ImageIO") }
        print("135000000-byte RGB, mmap, preview, strip overlap, every output pixel and ImageIO OK")
        let cancel = ScanRequest()
        let stopped = dir.appendingPathComponent("stopped.tif")
        do {
            try page.source.export(to: stopped, mode: .original, big: false,
                                   processor: ImageProcessor(backend: nil, jobs: 1, job: cancel)) { _ in cancel.cancel() }
            fatalError("Cancel")
        } catch is CancellationError {}
        precondition(!fm.fileExists(atPath: stopped.path))
        do { try page.source.export(to: result, mode: .original, big: true, processor: processor); fatalError() }
        catch is Failure {}
        let files = try fm.contentsOfDirectory(atPath: dir.path)
        precondition(files.count == 2)
        do { try Frame.checkSpace(bytes: size, available: size-1); fatalError("Disk") }
        catch is Failure {}
        do { _ = try Frame.captureBytes(27000,37000,bits: 16); fatalError("Classic TIFF") }
        catch is Failure {}
        let huge = TIFFOutput(w: 27000, h: 37000, bits: 16, channels: 3, xDPI: 3200, yDPI: 3200, forceBig: false)
        let header = try huge.header()
        precondition(huge.big && header[2] == 43)
        print("Cancellation, temporary cleanup, no overwrite, capacity and automatic BigTIFF header OK")
        // Разрежённый файл, первая строка расположена за границей 4 ГиБ.
        if offline {
            let path = dir.appendingPathComponent("sparse.tif")
            let spec = TIFFOutput(w: 2, h: 1, bits: 16, channels: 1, xDPI: 300, yDPI: 300, forceBig: true)
            var directory = try spec.header()
            let strip = 16+8+5*20+12
            let position: UInt64 = 0x100001000
            for i in 0..<8 { directory[strip+i] = UInt8(truncatingIfNeeded: position >> (i*8)) }
            try directory.write(to: path, options: .withoutOverwriting)
            let file = try FileHandle(forWritingTo: path)
            try file.seek(toOffset: position)
            try file.write(contentsOf: Data([34,12,78,56]))
            try file.close()
            let sparse = try TIFFSource(data: Data(contentsOf: path, options: .alwaysMapped))
            let pair = try sparse.strip(0..<1, rgb: false, job: job)
            precondition(pair == Data([34,12,78,56]))
            for i in 0..<8 { directory[strip+i] = 255 }
            directory.append(Data(repeating: 0, count: 4))
            do { _ = try TIFFSource(data: directory); fatalError("Offset overflow") } catch is Failure {}
            print("BigTIFF offset beyond 4 GiB and invalid 64-bit offset OK")
        }
        for big in [false,true] {
            let spec = TIFFOutput(w: 130, h: 127, bits: 16, channels: 3, xDPI: 300, yDPI: 450, forceBig: big)
            var bytes = try spec.header()
            var expected = Data()
            for i in 0..<spec.w*spec.h {
                let r = i*3, g = 65535-i, b = 1337
                for v in [r,g,b] { bytes.append(UInt8(v&255)); bytes.append(UInt8(v>>8)) }
                let v = (77*r+150*g+29*b)/256
                expected.append(UInt8(v&255))
                expected.append(UInt8(v>>8))
            }
            let rgb = try TIFFSource(data: bytes)
            let out = dir.appendingPathComponent(big ? "wide.tiff" : "simple.tiff")
            try rgb.export(to: out, mode: .gray, big: big, processor: processor)
            let gray = try LargePage.open(out, job: job)
            let pixels = try gray.source.strip(0..<spec.h, rgb: false, job: job)
            precondition(pixels == expected && gray.source.bits == 16 && gray.source.big == big)
            precondition(gray.source.yDPI == 450 && gray.source.xDPI == 300)
            if !big {
                let decoded = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(out as CFURL,nil)!,0,nil)!
                precondition(decoded.bitsPerComponent == 16 && decoded.width == spec.w)
            }
            bytes.removeLast()
            do { _ = try TIFFSource(data: bytes); fatalError("Truncated") } catch is Failure {}
        }
        print("TIFF, BigTIFF, RGB16 to Gray16, DPI, standalone decoding and truncated strip OK")
    }
}
