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
    let original: Frame
    var source: Frame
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
