import Foundation

struct Brightness {
    let bins: [Int]
    let otsu: Int
    let suggestion: FilterStep?

    init(_ values: [Int], pixels: Int) throws {
        guard values.count == 258, values.prefix(256).allSatisfy({ $0 >= 0 }),
              values.prefix(256).reduce(0, +) == pixels, (1...255).contains(values[256]),
              let code = UInt8(exactly: values[257]) else { throw Failure("Некорректная гистограмма") }
        bins = Array(values.prefix(256))
        otsu = values[256]
        let step = FilterStep(rawValue: code)
        guard code == 0 || step == .otsu || step == .contrast || step == .sauvola else {
            throw Failure("Неизвестный режим автоулучшения")
        }
        suggestion = step
    }
}

struct ScanTab: Identifiable {
    let id = UUID()
    var url: URL
    var lastFile: URL
    private(set) var original: Frame?
    var source: Frame?
    static let historyLimit = 64

    // Не подменяем снимок другим файлом по тому же пути после выгрузки.
    private struct Stamp: Equatable {
        let inode: UInt64
        let date: Date
        let bytes: UInt64

        init(_ url: URL) throws {
            let info = try FileManager.default.attributesOfItem(atPath: url.path)
            guard info[.type] as? FileAttributeType == .typeRegular,
                  let id = info[.systemFileNumber] as? NSNumber,
                  let size = info[.size] as? NSNumber,
                  let modified = info[.modificationDate] as? Date else {
                throw Failure("Не удалось проверить исходный файл")
            }
            inode = id.uint64Value
            date = modified
            bytes = size.uint64Value
        }
    }
    private var stamp: Stamp?

    var cacheBytes: Int {
        guard let image = original?.image else { return 0 }
        return image.bytesPerRow * image.height
    }

    var canUnload: Bool {
        original != nil && stamp != nil && edits == Edits() && !dirty && output == nil
    }

    mutating func unload() {
        guard canUnload, let stamp, (try? Stamp(url)) == stamp else { return }
        original = nil
        source = nil
    }

    init(file: URL, allowance: inout Int, selected: Bool) throws {
        url = file
        lastFile = file
        stamp = try? Stamp(file)
        let (_, w, h, _) = try Frame.inspect(file)
        if selected || stamp == nil || w*h*8 <= allowance {
            try restore()
            allowance = max(0, allowance - cacheBytes)
        }
    }

    func readOriginal() throws -> Frame {
        if let original { return original }
        guard let stamp, (try? Stamp(url)) == stamp else {
            throw Failure("Исходник изменён или недоступен. Открой файл заново.")
        }
        let frame = try Frame.load(url)
        guard (try? Stamp(url)) == stamp else { throw Failure("Исходник изменён во время чтения") }
        return frame
    }

    func readSource() throws -> Frame {
        if let source { return source }
        return try edits.apply(to: readOriginal())
    }

    mutating func restore() throws {
        let frame = try readOriginal()
        source = try edits.apply(to: frame)
        original = frame
    }
    var brightness: Brightness?
    var output: Frame?
    var outputNote: String?
    var outputColor: Filter?
    var outputSteps = [FilterStep]()
    var outputThreshold: UInt8?
    var display = Display.original
    var zoom: CGFloat = 1
    var fraction: CGFloat = 0.5
    var edits = Edits()
    var savedEdits = Edits()
    var outputSaved = false
    var history = [Edits]()
    var future = [Edits]()

    var title: String { url.lastPathComponent }
    var dirty: Bool { (edits != Edits() && edits != savedEdits) || (output != nil && !outputSaved) }

    init(url: URL, frame: Frame) {
        self.url = url
        lastFile = url
        stamp = try? Stamp(url)
        original = frame
        source = frame
    }

    mutating func apply(_ value: Edits, frame: Frame, step: Workspace.Step) {
        switch step {
        case .undo:
            history.removeLast()
            future.append(edits)
        case .redo:
            future.removeLast()
            history.append(edits)
        case .change:
            future.removeAll()
            history.append(edits)
        }
        if history.count > Self.historyLimit { history.removeFirst() }
        source = frame
        brightness = nil
        edits = value
        output = nil
        outputNote = nil
        outputColor = nil
        outputSteps = []
        outputThreshold = nil
        outputSaved = false
        display = .original
        zoom = 1
    }
}
