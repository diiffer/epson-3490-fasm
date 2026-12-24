import SwiftUI
import UniformTypeIdentifiers

enum Filter: String, CaseIterable {
    case gray = "Оттенки серого"
    case binary = "Чёрно-белый"
    case median = "Медиана 3×3"

    var icon: String {
        switch self {
        case .gray: return "circle.lefthalf.filled"
        case .binary: return "circle.righthalf.filled.inverse"
        case .median: return "square.grid.3x3"
        }
    }
}

enum Paper: String, CaseIterable {
    case a4 = "A4"
    case photo = "10 × 15 см"
    case full = "Весь планшет"
    case custom = "Выделение"

    func rect(bed: CGSize, selection: CGRect) -> CGRect {
        switch self {
        case .a4: return CGRect(x: 0, y: 0, width: 210.0/25.4, height: 297.0/25.4)
        case .photo: return CGRect(x: 0, y: 0, width: 100.0/25.4, height: 150.0/25.4)
        case .full: return CGRect(origin: .zero, size: bed)
        case .custom: return selection.applying(CGAffineTransform(scaleX: bed.width, y: bed.height))
        }
    }
}

enum Display: String, CaseIterable {
    case original = "Оригинал"
    case compare = "Сравнить"
    case filtered = "Результат"
}

final class Workspace: ObservableObject {
    @Published var source: Frame?
    @Published var output: Frame?
    @Published var overview: Frame?
    @Published var showingBed = false
    @Published var selection = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @Published var paper = Paper.a4
    @Published var dpi = 300
    @Published var filter = Filter.gray
    @Published var threshold = 128.0
    @Published var jobs = 4
    @Published var display = Display.original
    @Published var title = "Рабочая область"
    @Published var note = "Готово к работе"
    @Published var error: String?
    @Published var task: String?
    @Published var request: ScanRequest?
    @Published var zoom: CGFloat = 1
    @Published var lastFile: URL?
    private let queue = DispatchQueue(label: "scanline.processing", qos: .userInitiated)
    private let backend = Backend(binary: Bundle.main.resourceURL!.appendingPathComponent("server"))
    let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Scanline", isDirectory: true)
    var visible: Frame? { showingBed ? overview : display == .filtered ? output : source }

    func report(_ e: Error) {
        if e is CancellationError { note = "Отменено" }
        else { error = e.localizedDescription; note = "Операция прервана" }
    }

    func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    func load(_ url: URL) {
        task = "Открытие изображения…"
        queue.async {
            let frame = Result { try Frame.load(url) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    self.source = try frame.get()
                    self.output = nil
                    self.display = .original
                    self.showingBed = false
                    self.title = url.lastPathComponent
                    self.zoom = 1
                    self.lastFile = url
                    self.note = "Оригинал открыт"
                } catch { self.report(error) }
            }
        }
    }

    func capture(_ scanner: Scanner, overviewOnly: Bool) {
        let area = paper.rect(bed: scanner.bed, selection: selection)
        do {
            if !overviewOnly {
                try Frame.validate(Int(ceil(area.width * CGFloat(dpi))), Int(ceil(area.height * CGFloat(dpi))))
            }
        } catch { report(error); return }
        scanner.capture(area: overviewOnly ? nil : area, dpi: dpi, folder: folder) { result in
            do {
                switch try result.get() {
                case .overview(let frame):
                    self.overview = frame
                    self.showingBed = true
                    self.zoom = 1
                    self.note = "Выдели нужную область мышью"
                case .file(let url): self.load(url)
                }
            } catch { self.report(error) }
        }
    }

    func process() {
        guard let source else { return }
        let job = ScanRequest()
        request = job
        task = "Подготовка RGB…"
        let mode = filter, t = UInt8(threshold), n = UInt8(jobs)
        queue.async {
            let result = Result { () throws -> Frame in
                let rgb = try source.rgb(job)
                DispatchQueue.main.async { self.task = "Подключение к FASM…" }
                let port = try self.backend.start(job)
                DispatchQueue.main.async { self.task = "Обработка · \(mode.rawValue)…" }
                let bytes = try job.process(rgb, width: source.w, height: source.h, jobs: n,
                                            threshold: mode == .binary ? t : nil, median: mode == .median, port: port)
                return try source.grayscale(bytes)
            }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do {
                    try job.check()
                    self.output = try result.get()
                    self.showingBed = false
                    self.display = .compare
                    self.note = mode.rawValue + (mode == .binary ? " · порог \(t)" : "") + " · FASM"
                } catch { self.report(error) }
            }
        }
    }

    func save() {
        guard let frame = display == .original ? source : output else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = URL(fileURLWithPath: title).deletingPathExtension().lastPathComponent
            + (display == .original ? "-original.png" : "-result.png")
        if panel.runModal() == .OK, let url = panel.url {
            guard !FileManager.default.fileExists(atPath: url.path) else {
                error = "Файл уже существует. Выбери другое имя, чтобы сохранить обе версии."
                return
            }
            task = "Экспорт PNG…"
            queue.async {
                let result = Result { try frame.save(url) }
                DispatchQueue.main.async {
                    self.task = nil
                    do {
                        try result.get()
                        self.lastFile = url
                        self.note = "PNG сохранён"
                    } catch { self.report(error) }
                }
            }
        }
    }

    func shutdown() {
        request?.cancel()
        queue.sync { self.backend.stop() }
    }
}
