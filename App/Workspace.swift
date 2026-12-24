import SwiftUI
import UniformTypeIdentifiers

enum Filter: String, CaseIterable {
    case clean = "Удалить фон"
    case gray = "Оттенки серого"
    case binary = "Чёрно-белый"
    case median = "Медиана 3×3"

    var hint: String {
        switch self {
        case .clean: return "Осветлить бумагу и тени · серый"
        case .gray: return "Сохранить полутона"
        case .binary: return "Выделить текст и линии"
        case .median: return "Убрать точечный шум"
        }
    }

    var icon: String {
        switch self {
        case .clean: return "sun.max"
        case .gray: return "circle.lefthalf.filled"
        case .binary: return "circle.lefthalf.striped.horizontal"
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
    case original = "Снимок"
    case compare = "Сравнить"
    case filtered = "Результат"
}

final class Workspace: ObservableObject {
    private(set) var draft = PDFDraft()
    @Published var pages = [SheetPage]()
    @Published var pdfChanged = false {
        didSet {
            do { try draft.checkpoint(pages, changed: pdfChanged) }
            catch { self.error = "Не удалось обновить черновик. Сохрани PDF вручную." }
        }
    }
    @Published var showPages = false
    private(set) var original: Frame?
    @Published var edits = Edits()
    @Published var history = [Edits]()
    @Published var cropping = false
    @Published var cropRect = CGRect.zero
    @Published var source: Frame?
    @Published var output: Frame?
    @Published var overview: Frame?
    @Published var showingBed = false
    @Published var selection = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @Published var paper = Paper.a4 { didSet { defaults.set(paper.rawValue, forKey: "paper") } }
    @Published var dpi = 300 { didSet { defaults.set(dpi, forKey: "dpi") } }
    @Published var filter = Filter.gray { didSet { defaults.set(filter.rawValue, forKey: "filter") } }
    @Published var threshold = 128.0 { didSet { defaults.set(threshold, forKey: "threshold") } }
    @Published var jobs = 4 { didSet { defaults.set(jobs, forKey: "jobs") } }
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

    private let defaults = UserDefaults.standard

    init() {
        let stored = UserDefaults.standard
        if let f = Filter(rawValue: stored.string(forKey: "filter") ?? "") { filter = f }
        if let p = Paper(rawValue: stored.string(forKey: "paper") ?? ""), p != .custom { paper = p }
        let n = stored.integer(forKey: "jobs")
        if (1...8).contains(n) { jobs = n }
        let d = stored.integer(forKey: "dpi")
        if [72, 150, 200, 300, 400, 600, 1200, 1600, 2400, 3200].contains(d) { dpi = d }
        if let t = stored.object(forKey: "threshold") as? Double, (0...255).contains(t) { threshold = t }
    }

    func beginCrop() {
        showingBed = false
        display = .original
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        cropping = true
    }

    func edit(_ change: (inout Edits) -> Void) {
        var next = edits
        change(&next)
        apply(next)
    }

    func undoEdit() {
        if let last = history.last { apply(last, undo: true) }
    }

    func apply(_ value: Edits, undo: Bool = false) {
        guard let original, task == nil else { return }
        cropping = false
        task = "Применение правок…"
        queue.async {
            let result = Result { try value.apply(to: original) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    let frame = try result.get()
                    if undo { _ = self.history.popLast() }
                    else { self.history.append(self.edits) }
                    self.edits = value
                    self.source = frame
                    self.output = nil
                    self.display = .original
                    self.zoom = 1
                    self.note = value == Edits() ? "Исходный снимок" : "Правки применены"
                } catch { self.report(error) }
            }
        }
    }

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

    func closeFile() {
        guard source != nil, task == nil, !showingBed else { return }
        original = nil
        source = nil
        output = nil
        edits = Edits()
        history.removeAll()
        cropping = false
        cropRect = .zero
        display = .original
        zoom = 1
        lastFile = nil
        title = "Рабочая область"
        showingBed = overview != nil
        note = "Файл закрыт"
    }

    func load(_ url: URL, button: EpsonButton? = nil) {
        task = "Открытие изображения…"
        queue.async {
            let frame = Result { try Frame.load(url) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    self.source = try frame.get()
                    self.original = self.source
                    self.edits = Edits()
                    self.history.removeAll()
                    self.cropping = false
                    self.output = nil
                    self.display = .original
                    self.showingBed = false
                    self.title = url.lastPathComponent
                    self.zoom = 1
                    self.lastFile = url
                    self.note = "Оригинал открыт"
                    switch button {
                    case .pdf: self.addPage()
                    case .copy:
                        guard let frame = self.source else { return }
                        let size = NSSize(width: Double(frame.w)*72/max(1, frame.dpi),
                                          height: Double(frame.h)*72/max(1, frame.dpi))
                        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
                        view.image = NSImage(cgImage: frame.image, size: size)
                        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
                        info.horizontalPagination = .fit
                        info.verticalPagination = .fit
                        let printJob = NSPrintOperation(view: view, printInfo: info)
                        printJob.showsPrintPanel = true
                        printJob.run()
                    case .mail:
                        guard let service = NSSharingService(named: .composeEmail),
                              service.canPerform(withItems: [url]) else {
                            self.error = "Нет почтовой программы. Скан сохранён в папке Scanline."
                            return
                        }
                        service.perform(withItems: [url])
                    default: break
                    }
                } catch { self.report(error) }
            }
        }
    }

    func capture(_ scanner: Scanner, overviewOnly: Bool, button: EpsonButton? = nil) {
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
                    self.cropping = false
                    self.overview = frame
                    self.showingBed = true
                    self.zoom = 1
                    self.note = "Выдели нужную область мышью"
                case .file(let url): self.load(url, button: button)
                }
            } catch { self.report(error) }
        }
    }

    func analyze(_ mode: ScanRequest.Analysis) {
        guard let source, task == nil else { return }
        let job = ScanRequest()
        request = job
        task = "Анализ документа · FASM…"
        let n = UInt8(jobs)
        queue.async {
            let result = Result { () throws -> ([Int], Int, Int) in
                let frame = try Edits().apply(to: source, maxSide: 1600)
                let rgb = try frame.rgb(job)
                let session = try self.backend.start(job)
                let bytes = try job.process(rgb, width: frame.w, height: frame.h, jobs: n,
                                            threshold: nil, median: false, session: session, analysis: mode)
                let values = bytes.withUnsafeBytes { raw in
                    (0..<4).map { Int(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self)) }
                }
                return (values, frame.w, frame.h)
            }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do {
                    try job.check()
                    let (v, width, height) = try result.get()
                    if mode == .deskew {
                        guard (-90...90).contains(v[0]), v[0] != 0 else {
                            self.note = "Уверенный наклон не найден. Снимок оставлен без изменений."
                            return
                        }
                        self.edit { $0.angle += atan(Double(v[0]) / 512) }
                        return
                    }
                    let w = CGFloat(width), h = CGFloat(height)
                    guard v[0] >= 0, v[1] >= 0, v[2] <= width, v[3] <= height,
                          v[2]-v[0] >= 8, v[3]-v[1] >= 8 else {
                        self.note = "Границы не найдены. Выдели лист вручную."
                        return
                    }
                    let box = CGRect(x: CGFloat(v[0])/w, y: CGFloat(v[1])/h,
                                     width: CGFloat(v[2]-v[0])/w, height: CGFloat(v[3]-v[1])/h)
                    self.beginCrop()
                    self.zoom = 1
                    self.cropRect = box.insetBy(dx: -0.01, dy: -0.01)
                        .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    self.note = "Проверь рамку перед обрезкой"
                } catch { self.report(error) }
            }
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
                let session = try self.backend.start(job)
                DispatchQueue.main.async { self.task = "Обработка · \(mode.rawValue)…" }
                let bytes = try job.process(rgb, width: source.w, height: source.h, jobs: n,
                                            threshold: mode == .binary ? t : nil, median: mode == .median, session: session, paper: mode == .clean)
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

    func addPage() {
        guard let frame = display == .original ? source : output else { return }
        task = "Добавление страницы…"
        queue.async {
            let item = Result { try self.draft.snapshot(frame) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    self.pages.append(try item.get())
                    self.pdfChanged = true
                    self.note = "Добавлена страница №\(self.pages.count)"
                } catch { self.report(error) }
            }
        }
    }

    func savePDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Документ.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = pages
        task = "Экспорт PDF…"
        queue.async {
            let result = Result { try PDFDraft.export(snapshot, to: url) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    try result.get()
                    self.pdfChanged = false
                    self.lastFile = url
                    self.note = "PDF сохранён · страниц: \(snapshot.count)"
                } catch { self.report(error) }
            }
        }
    }

    func save() {
        guard let frame = display == .original ? source : output else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = URL(fileURLWithPath: title).deletingPathExtension().lastPathComponent
            + (display == .original ? (edits == Edits() ? "-original.png" : "-edit.png") : "-result.png")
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

    func offerRecovery() {
        guard pages.isEmpty, task == nil else { return }
        for saved in PDFDraft.recoverable() {
            let alert = NSAlert()
            alert.messageText = "Восстановить черновик PDF?"
            alert.informativeText = "После прерванного сеанса осталось страниц: \(saved.order.count)."
            alert.addButton(withTitle: "Восстановить")
            alert.addButton(withTitle: "Позже")
            alert.addButton(withTitle: "Удалить черновик").hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                let expected = saved.order.count
                let restored = saved.restore()
                guard !restored.isEmpty else {
                    error = "Не удалось прочитать страницы. Черновик оставлен на диске."
                    return
                }
                draft = saved
                pages = restored
                pdfChanged = true
                note = "Восстановлено страниц: \(pages.count) из \(expected)"
                showPages = true
                return
            case .alertThirdButtonReturn: saved.clean()
            default: return
            }
        }
    }

    func suspend() {
        request?.cancel()
        backend.interrupt()
        queue.async { self.backend.stop() }
    }

    func shutdown() {
        backend.interrupt()
        request?.cancel()
        queue.sync { self.backend.stop(); self.draft.clean() }
    }
}
