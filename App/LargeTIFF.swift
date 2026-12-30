import AppKit
import Darwin

// Несжатые полосы и TIFF LZW. Все смещения проверяем до чтения из mmap.
private struct TIFFDirectory {
    let data: Data
    let little: Bool
    let big: Bool
    private var fields = [Int: (type: Int, count: Int, offset: Int)]()
    static let damaged = Failure("Недопустимый заголовок или границы полос TIFF")

    func read(_ pos: Int, _ size: Int) throws -> Int {
        guard pos >= 0, pos <= data.count-size else { throw Self.damaged }
        var result: UInt64 = 0
        for i in 0..<size {
            result = (result << 8) | UInt64(data[pos + (little ? size-1-i : i)])
        }
        guard let value = Int(exactly: result) else { throw Self.damaged }
        return value
    }

    init(_ bytes: Data) throws {
        guard bytes.count >= 16, bytes.startIndex == 0, bytes[0] == bytes[1],
              bytes[0] == 73 || bytes[0] == 77 else { throw Self.damaged }
        data = bytes
        little = bytes[0] == 73
        let magic = bytes[little ? 2 : 3]
        guard bytes[little ? 3 : 2] == 0, magic == 42 || magic == 43 else { throw Self.damaged }
        big = magic == 43
        if big {
            guard try read(4,2) == 8, try read(6,2) == 0 else { throw Self.damaged }
        }
        let word = big ? 8 : 4, entry = big ? 20 : 12, length = big ? 8 : 2
        let start = try read(word, word)
        let count = try read(start, length)
        guard count > 0, count <= 512, start <= data.count-length-count*entry-word else { throw Self.damaged }
        guard try read(start+length+count*entry,word) == 0 else {
            throw Failure("Открой одностраничный TIFF")
        }
        for i in 0..<count {
            let at = start+length+i*entry
            let tag = try read(at,2)
            guard [256,257,258,259,262,266,273,274,277,278,279,282,283,284,296,317,339].contains(tag) else { continue }
            let type = try read(at+2,2)
            guard fields[tag] == nil, [3,4,5,16].contains(type), (type != 16 || big),
                  (type == 5) == (tag == 282 || tag == 283) else { throw Self.damaged }
            let n = try read(at+4,word)
            guard n >= 1, n <= 200000 else { throw Self.damaged }
            let bytes = n * (type == 3 ? 2 : type == 4 ? 4 : 8)
            let slot = at+4+word
            let offset = bytes <= word ? slot : try read(slot,word)
            guard offset <= data.count-bytes else { throw Self.damaged }
            fields[tag] = (type,n,offset)
        }
    }

    func values(_ tag: Int) throws -> [Int] {
        guard let f = fields[tag] else { return [] }
        let size = f.type == 3 ? 2 : f.type == 4 ? 4 : 8
        return try (0..<f.count).map { try read(f.offset+$0*size,size) }
    }

    func value(_ tag: Int, _ fallback: Int = 0) throws -> Int {
        let v = try values(tag)
        guard v.count <= 1 else { throw Self.damaged }
        return v.first ?? fallback
    }

    func density(_ tag: Int) throws -> Double {
        guard let f = fields[tag], f.count == 1 else { return 72 }
        let divisor = try read(f.offset+4,4)
        let unit = try value(296,2)
        guard divisor > 0, unit == 2 || unit == 3 else { return 72 }
        let dpi = try Double(read(f.offset,4))/Double(divisor)*(unit == 3 ? 2.54 : 1)
        return (1...100000).contains(dpi) ? dpi : 72
    }
}

final class TIFFSource {
    let w, h, bits, channels: Int
    let xDPI, yDPI: Double
    let big: Bool
    let little: Bool
    private let data: Data
    private let offsets: [Int]
    private let lengths: [Int]
    private let compressed, horizontal: Bool
    private let rows: Int
    var stride: Int { w*channels*(bits/8) }

    init(data: Data) throws {
        let dir = try TIFFDirectory(data)
        w = try dir.value(256)
        h = try dir.value(257)
        channels = try dir.value(277,1)
        let depths = try dir.values(258)
        bits = depths.first ?? 0
        let samples = try dir.values(339)
        let compression = try dir.value(259,1)
        let predictor = try dir.value(317,1)
        compressed = compression == 5
        horizontal = predictor == 2
        guard (1...200000).contains(w), (1...200000).contains(h),
              channels == 1 || channels == 3, bits == 8 || bits == 16,
              depths == Array(repeating: bits, count: channels),
              samples.isEmpty || samples == Array(repeating: 1, count: channels),
              (compression == 1 || compressed), try dir.value(262) == (channels == 1 ? 1 : 2),
              try dir.value(266,1) == 1, try dir.value(274,1) == 1,
              try dir.value(284,1) == 1, (predictor == 1 || (compressed && horizontal)) else {
            throw Failure("Нужен TIFF без сжатия или с LZW, RGB или серый, 8 либо 16 бит, с горизонтальными полосами")
        }
        let rowBytes = w*channels*(bits/8)
        rows = min(h,try dir.value(278,h))
        offsets = try dir.values(273)
        lengths = try dir.values(279)
        guard rows > 0, offsets.count == (h+rows-1)/rows, lengths.count == offsets.count,
              (compressed ? h*rowBytes <= 32*1024*1024*1024 : h*rowBytes <= data.count) else { throw TIFFDirectory.damaged }
        for i in offsets.indices {
            let expected = min(rows,h-i*rows)*rowBytes
            guard lengths[i] > 0, offsets[i] <= data.count-lengths[i] else { throw TIFFDirectory.damaged }
            if compressed {
                guard expected <= 16*1024*1024, lengths[i] <= 32*1024*1024 else {
                    throw Failure("Слишком большая полоса LZW")
                }
            } else if lengths[i] != expected { throw TIFFDirectory.damaged }
        }
        xDPI = try dir.density(282)
        yDPI = try dir.density(283)
        little = dir.little
        big = dir.big
        self.data = data
    }

    // Словарь TIFF LZW хранит диапазоны уже распакованных байтов.
    // Код 256 сбрасывает таблицу, 257 завершает отдельную полосу.
    private func decode(_ index: Int, job: ScanRequest) throws -> Data {
        let size = min(rows,h-index*rows)*stride
        var output = Data(count: size)
        try data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            try output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                var table = Array(repeating: 0..<0, count: 4096)
                var pos = offsets[index]
                let end = pos+lengths[index]
                var width = 9, next = 258, previous = 0, used = 0
                var buffer = 0, available = 0
                var cleared = false
                while true {
                    if (pos & 0x3fff) < 2 { try job.check() }
                    while available < width {
                        guard pos < end else { throw TIFFDirectory.damaged }
                        buffer = (buffer << 8) | Int(src[pos])
                        available += 8
                        pos += 1
                    }
                    available -= width
                    let code = (buffer >> available) & ((1 << width)-1)
                    if code == 256 {
                        cleared = true
                        next = 258
                        width = 9
                        previous = used
                        continue
                    }
                    guard cleared else { throw TIFFDirectory.damaged }
                    if code == 257 {
                        guard used == size else { throw TIFFDirectory.damaged }
                        break
                    }
                    let start = used
                    if code < 256 {
                        guard used < size else { throw TIFFDirectory.damaged }
                        dst[used] = UInt8(code)
                        used += 1
                    } else {
                        guard code <= next, previous < used else { throw TIFFDirectory.damaged }
                        // Если код только создаётся, строка равна предыдущей плюс её первый байт.
                        let range = code == next ? previous..<used : table[code]
                        let length = range.count + (code == next ? 1 : 0)
                        guard length <= size-used else { throw TIFFDirectory.damaged }
                        for i in range {
                            dst[used] = dst[i]
                            used += 1
                        }
                        if code == next {
                            dst[used] = dst[previous]
                            used += 1
                        }
                    }
                    if previous < start && next < table.count {
                        table[next] = previous..<(start+1)
                        next += 1
                        if width < 12 && next == (1 << width)-1 { width += 1 }
                    }
                    previous = start
                }
                // Predictor 2 суммирует значения одного канала в пределах строки.
                guard horizontal else { return }
                let step = channels*(bits/8)
                for base in Swift.stride(from: 0, to: size, by: stride) {
                    try job.check()
                    if bits == 8 {
                        for i in base+step..<base+stride { dst[i] &+= dst[i-step] }
                    } else {
                        for i in Swift.stride(from: base+step, to: base+stride, by: 2) {
                            let lo = little ? i : i+1, hi = little ? i+1 : i
                            let sum = Int(dst[lo]) + Int(dst[lo-step])
                            dst[lo] = UInt8(truncatingIfNeeded: sum)
                            dst[hi] &+= dst[hi-step] &+ UInt8(sum >> 8)
                        }
                    }
                }
            }
        }
        return output
    }

    // В памяти одновременно нужна только одна распакованная полоса.
    private func withRows(_ range: Range<Int>, step: Int = 1, job: ScanRequest,
                          body: (UnsafeRawBufferPointer, Int, Int) -> Void) throws {
        var row = range.lowerBound
        while row < range.upperBound {
            try job.check()
            let index = row/rows
            let last = min(range.upperBound,(index+1)*rows)
            let block = compressed ? try decode(index, job: job) : data
            let offset = compressed ? 0 : offsets[index]
            try block.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                while row < last {
                    try job.check()
                    body(src, offset+(row%rows)*stride, row)
                    row += step
                }
            }
        }
    }

    func preview(_ job: ScanRequest) throws -> Frame {
        let scale = max(1,(max(w,h)+1199)/1200)
        let width = (w+scale-1)/scale, height = (h+scale-1)/scale
        var rgb = Data(count: width*height*3)
        try rgb.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) in
            try withRows(0..<h, step: scale, job: job) { from, base, row in
                let y = row/scale
                for x in 0..<width {
                    let j = base+x*scale*channels*(bits/8)
                    for c in 0..<3 {
                        to[3*(y*width+x)+c] = from[j+(channels == 1 ? 0 : c)*(bits/8)+(bits == 16 && little ? 1 : 0)]
                    }
                }
            }
        }
        return try Frame.fromRGB(rgb, width: width, height: height, dpi: xDPI/Double(scale))
    }

    func strip(_ range: Range<Int>, rgb: Bool, job: ScanRequest) throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= h, !range.isEmpty else { throw TIFFDirectory.damaged }
        let bytes = bits/8
        let line = w*bytes*(rgb ? 3 : channels)
        guard range.count*line <= limit else { throw Failure("Превышен размер полосы") }
        var result = Data(count: line*range.count)
        try result.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            try withRows(range, job: job) { src, start, y in
                let base = (y-range.lowerBound)*line
                if channels == 1 && rgb {
                    for x in 0..<w {
                        for c in 0..<3 {
                            let j = base+(x*3+c)*bytes
                            dst[j] = src[start+x*bytes]
                            if bytes == 2 { dst[j+1] = src[start+x*bytes+1] }
                        }
                    }
                } else {
                    dst.baseAddress!.advanced(by: base).copyMemory(from: src.baseAddress!.advanced(by: start),
                                                                 byteCount: line)
                }
                if !little && bytes == 2 {
                    for j in Swift.stride(from: base, to: base+line, by: 2) { dst.swapAt(j,j+1) }
                }
            }
        }
        return result
    }
}

struct TIFFOutput {
    let w, h, bits, channels: Int
    let xDPI, yDPI: Double
    let forceBig: Bool
    var stride: Int { w*channels*(bits/8) }
    var big: Bool { forceBig || stride*h > Int(UInt32.max)-1048576 }
    var rows: Int { min(h,max(1,8*1024*1024/stride)) }

    // Сначала строим каталог, затем дописываем пиксели без повторного копирования.
    func header() throws -> Data {
        guard (1...200000).contains(w), (1...200000).contains(h), [1,3].contains(channels),
              [8,16].contains(bits), (1...100000).contains(xDPI), (1...100000).contains(yDPI)
        else { throw TIFFDirectory.damaged }
        let entries = 13, word = big ? 8 : 4
        let start = word*2
        let length = big ? 8 : 2
        let entry = big ? 20 : 12
        let strips = (h+rows-1)/rows
        var output = Data(count: start+length+entry*entries+word)
        func put(_ at: Int, _ value: Int, _ size: Int) {
            for j in 0..<size { output[at+j] = UInt8(truncatingIfNeeded: value >> (j*8)) }
        }
        var index = 0
        func field(_ tag: Int, _ type: Int, _ n: Int, _ values: [Int]) -> Int {
            let at = start+length+entry*index
            index += 1
            put(at,tag,2)
            put(at+2,type,2)
            put(at+4,n,word)
            let slot = at+4+word, bytes = type == 3 ? 2 : type == 16 ? 8 : 4
            var offset = slot
            if values.count*bytes > word {
                while output.count%8 != 0 { output.append(0) }
                offset = output.count
                put(slot,offset,word)
                output.append(Data(count: values.count*bytes))
            }
            for (i,value) in values.enumerated() { put(offset+i*bytes,value,bytes) }
            return offset
        }
        put(0,0x4949,2)
        put(2,big ? 43 : 42,2)
        if big { put(4,8,2) }
        put(word,start,word)
        put(start,entries,length)
        _ = field(256,4,1,[w])
        _ = field(257,4,1,[h])
        _ = field(258,3,channels,Array(repeating: bits, count: channels))
        _ = field(259,3,1,[1])
        _ = field(262,3,1,[channels == 1 ? 1 : 2])
        let offsets = field(273,big ? 16 : 4,strips,Array(repeating: 0, count: strips))
        _ = field(277,3,1,[channels])
        _ = field(278,4,1,[rows])
        _ = field(279,big ? 16 : 4,strips,(0..<strips).map { min(rows,h-$0*rows)*stride })
        _ = field(282,5,1,[Int((xDPI*1000).rounded()),1000])
        _ = field(283,5,1,[Int((yDPI*1000).rounded()),1000])
        _ = field(284,3,1,[1])
        _ = field(296,3,1,[2])
        while output.count%8 != 0 { output.append(0) }
        for i in 0..<strips { put(offsets+i*word,output.count+i*rows*stride,word) }
        return output
    }
}

enum StripMode: String, CaseIterable {
    case original = "Исходные каналы"
    case gray = "Оттенки серого"
    case median = "Медиана 3×3"
    case clean = "Удалить фон"
    case dust = "Убрать пыль"

    var step: FilterStep? {
        switch self {
        case .median: return .median
        case .clean: return .clean
        case .dust: return .dust
        default: return nil
        }
    }

    var margin: Int { self == .clean ? 16 : step == nil ? 0 : 1 }
}

extension TIFFSource {
    func output(_ mode: StripMode, big: Bool) -> TIFFOutput {
        TIFFOutput(w: w, h: h, bits: bits, channels: mode == .original ? channels : 1,
                   xDPI: xDPI, yDPI: yDPI, forceBig: big)
    }

    func export(to url: URL, mode: StripMode, big: Bool, processor: ImageProcessor,
                progress: (Int) -> Void = { _ in }) throws {
        let job = processor.job
        try job.check()
        guard bits == 8 || mode.step == nil else { throw Failure("Фильтр требует 8 бит на канал") }
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("Выбери новое имя для TIFF")
        }
        let folder = url.deletingLastPathComponent()
        let spec = output(mode, big: big)
        let header = try spec.header()
        let capacity = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        try Frame.checkSpace(bytes: header.count+spec.stride*h+1048576, available: capacity)
        let temp = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        let fd = Darwin.open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure("Не удалось создать временный TIFF") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close(); try? FileManager.default.removeItem(at: temp) }
        try file.write(contentsOf: header)
        let rows = max(1,16*1024*1024/(w*3*(bits/8)))
        for start in Swift.stride(from: 0, to: h, by: rows) {
            let end = min(start+rows,h)
            try autoreleasepool {
                try job.check()
                if mode == .original || (channels == 1 && mode == .gray) {
                    try file.write(contentsOf: strip(start..<end, rgb: false, job: job))
                } else {
                    let range = max(0,start-mode.margin)..<min(h,end+mode.margin)
                    let rgb = try strip(range, rgb: true, job: job)
                    let bytes = try processor.strip(rgb, width: w, height: range.count, bits: bits, step: mode.step)
                    let offset = (start-range.lowerBound)*spec.stride
                    try file.write(contentsOf: bytes[offset..<offset+(end-start)*spec.stride])
                }
            }
            progress(end*100/h)
        }
        try job.check()
        guard try file.offset() == UInt64(header.count+spec.stride*h) else { throw TIFFDirectory.damaged }
        try file.synchronize()
        try file.close()
        try job.check()
        try FileManager.default.moveItem(at: temp, to: url)
    }
}

struct LargePage: Identifiable {
    let id = UUID()
    let source: TIFFSource
    let preview: Frame
    let name: String

    static func open(_ url: URL, job: ScanRequest) throws -> LargePage {
        try job.check()
        let fm = FileManager.default
        let stats = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard stats.isRegularFile == true, stats.isSymbolicLink != true, let size = stats.fileSize,
              size > 0, size <= 32*1024*1024*1024 else { throw Failure("Нужен обычный файл TIFF до 32 ГиБ") }
        // Маппинг собственной копии исключает усечение файла другим приложением.
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let copy = root.appendingPathComponent("source.tif")
        let capacity = try root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let sourceVolume = try url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject,
           let tempVolume = try root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject,
           !sourceVolume.isEqual(tempVolume) {
            try Frame.checkSpace(bytes: size+1048576, available: capacity)
        }
        try fm.copyItem(at: url, to: copy)
        try job.check()
        let fd = Darwin.open(copy.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure("Не удалось открыть TIFF") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd,&st) == 0, st.st_size == size, (st.st_mode & S_IFMT) == S_IFREG,
              let addr = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), addr != MAP_FAILED else {
            throw Failure("Не удалось отобразить TIFF в память")
        }
        let bytes = Data(bytesNoCopy: addr, count: size, deallocator: .unmap)
        try fm.removeItem(at: copy)
        let source = try TIFFSource(data: bytes)
        let preview = try source.preview(job)
        return LargePage(source: source, preview: preview, name: url.deletingPathExtension().lastPathComponent)
    }
}

extension Workspace {
    func openLarge(_ url: URL) {
        guard task == nil, !batchActive else { return }
        let job = ScanRequest()
        request = job
        task = "Открытие полос TIFF…"
        queue.async {
            let item = Result { try LargePage.open(url, job: job) }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do { try job.check(); self.largePage = try item.get() }
                catch { self.report(error) }
            }
        }
    }

    func exportLarge(_ page: LargePage, to url: URL, mode: StripMode, big: Bool) {
        guard task == nil, !batchActive, page.id == largePage?.id else { return }
        let job = ScanRequest()
        request = job
        task = "Запись TIFF…"
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: UInt8(jobs), job: job)
        queue.async {
            let result = Result {
                try page.source.export(to: url, mode: mode, big: big, processor: processor) { percent in
                    DispatchQueue.main.async { self.task = "Запись TIFF · \(percent)%" }
                }
            }
            DispatchQueue.main.async {
                self.request = nil
                self.task = nil
                self.largePage = nil
                do {
                    try result.get()
                    self.lastFile = url
                    self.note = "Сохранён TIFF · \(url.lastPathComponent)"
                } catch { self.report(error) }
            }
        }
    }
}
