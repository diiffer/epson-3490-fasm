import SwiftUI
import UniformTypeIdentifiers

enum Filter: String, CaseIterable, Codable {
    case smart = "Бережная очистка"
    case dust = "Убрать пыль"
    case bleed = "Ослабить просвет"
    case automatic = "Авто по кадру"
    case color = "Без обработки"
    case restore = "Восстановить цвет"
    case clean = "Удалить фон"
    case gray = "Оттенки серого"
    case binary = "Чёрно-белый"
    case median = "Медиана 3×3"
    case otsu = "Порог Оцу"
    case contrast = "Автоконтраст"
    case sauvola = "Порог Сауволы"
    case sharpen = "Резкость"
    case gaussian = "Размытие Гаусса"
    case sobel = "Контуры Собеля"
    case thicken = "Утолщить штрихи"
    case thin = "Истончить штрихи"
    case invert = "Инверсия"

    var hint: String {
        switch self {
        case .smart: return "Пыль, тени и чёрные края · сохранить цвет"
        case .dust: return "Убрать одиночные точки на бумаге · серый"
        case .bleed: return "Осветлить бледные тени оборота · серый"
        case .automatic: return "Выбор фильтра по гистограмме всего листа"
        case .color: return "Сохранить цвет и ручные правки"
        case .restore: return "Коррекция каналов RGB на 50%"
        case .clean: return "Осветлить бумагу и тени · серый"
        case .gray: return "Сохранить полутона"
        case .binary: return "Выделить текст и линии"
        case .median: return "Убрать точечный шум"
        case .otsu: return "Разделить фон и текст по яркости всего листа"
        case .contrast: return "Растянуть диапазон яркости от чёрного до белого"
        case .sauvola: return "Выделить текст на неравномерном фоне в окне 15×15"
        case .sharpen: return "Усилить перепады яркости на границах"
        case .gaussian: return "Сгладить мелкий шум в окне 3×3"
        case .sobel: return "Показать светлые контуры на тёмном фоне"
        case .thicken: return "Расширить тёмные линии на один пиксель"
        case .thin: return "Сузить тёмные линии на один пиксель"
        case .invert: return "Поменять местами светлые и тёмные тона"
        }
    }

    var icon: String {
        switch self {
        case .smart: return "doc.badge.gearshape"
        case .dust: return "eraser"
        case .bleed: return "square.on.square"
        case .automatic: return "wand.and.stars"
        case .color: return "photo"
        case .restore: return "slider.horizontal.3"
        case .clean: return "sun.max"
        case .gray: return "circle.lefthalf.filled"
        case .binary: return "circle.lefthalf.striped.horizontal"
        case .median: return "square.grid.3x3"
        case .otsu: return "circle.lefthalf.filled"
        case .contrast: return "sun.min"
        case .sauvola: return "text.viewfinder"
        case .sharpen: return "triangle"
        case .gaussian: return "drop"
        case .sobel: return "square.dashed"
        case .thicken: return "plus.square"
        case .thin: return "minus.square"
        case .invert: return "circle.righthalf.filled"
        }
    }
}

extension FilterStep {
    var filter: Filter {
        switch self {
        case .dust: return .dust
        case .bleed: return .bleed
        case .automatic: return .automatic
        case .median: return .median
        case .otsu: return .otsu
        case .contrast: return .contrast
        case .sauvola: return .sauvola
        case .sharpen: return .sharpen
        case .gaussian: return .gaussian
        case .sobel: return .sobel
        case .thicken: return .thicken
        case .thin: return .thin
        case .invert: return .invert
        case .clean: return .clean
        case .binary: return .binary
        }
    }

    var shortName: String {
        switch self {
        case .dust: return "Пыль"
        case .bleed: return "Просвет"
        case .automatic: return "Авто"
        case .median: return "Медиана"
        case .otsu: return "Оцу"
        case .contrast: return "Контраст"
        case .sauvola: return "Саувола"
        case .sharpen: return "Резкость"
        case .gaussian: return "Гаусс"
        case .sobel: return "Собель"
        case .thicken: return "Толще"
        case .thin: return "Тоньше"
        case .invert: return "Инверсия"
        case .clean: return "Фон"
        case .binary: return "Ч/б"
        }
    }
}

enum Paper: String, CaseIterable, Codable {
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

enum Display: String, CaseIterable, Codable {
    case original = "Снимок"
    case compare = "Сравнить"
    case filtered = "Результат"
}

final class Workspace: ObservableObject {
    private(set) var draft = PDFDraft()
    @Published private(set) var pages = [SheetPage]()
    @Published private(set) var pdfChanged = false
    @Published var editionDirty = false
    @Published var showPages = false {
        didSet { if !showPages && pdfCropping { pdfCropping = false } }
    }
    @Published var showOCR = false
    @Published var showPhotos = false
    @Published var selectedPages = Set<UUID>()
    @Published var focusedPage: UUID?
    @Published var pdfNote = "Готово к работе"
    @Published private(set) var pdfUndo = [[SheetPage]]()
    @Published private(set) var pdfRedo = [[SheetPage]]()
    var canClearPDF: Bool { !pages.isEmpty || !pdfUndo.isEmpty || !pdfRedo.isEmpty }
    private var savedOrder = [UUID]()
    var selected: [SheetPage] { pages.filter { selectedPages.contains($0.id) } }
    var pageIndex: Int? { pages.firstIndex { $0.id == focusedPage } }

    func choose(_ id: UUID, extend: Bool = false, range: Bool = false) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        if range, let start = pageIndex {
            selectedPages = Set(pages[min(start,i)...max(start,i)].map(\.id))
        } else if extend {
            if selectedPages.contains(id), selectedPages.count > 1 {
                selectedPages.remove(id)
                if focusedPage == id { focusedPage = selected.first?.id }
                return
            }
            selectedPages.insert(id)
        } else { selectedPages = [id] }
        focusedPage = id
    }

    private func checkpoint() {
        pdfChanged = !pages.isEmpty && pages.map(\.id) != savedOrder
        do { try draft.checkpoint(pages, changed: pdfChanged, retaining: (pdfUndo + pdfRedo).flatMap { $0 }) }
        catch { self.error = "Не удалось обновить черновик. Сохрани PDF вручную." }
    }

    func replacePages(_ next: [SheetPage], selection: Set<UUID>, history: Bool = true) {
        let oldIndex = pageIndex ?? 0
        if history {
            pdfUndo.append(pages)
            if pdfUndo.count > 20 { pdfUndo.removeFirst() }
            pdfRedo.removeAll()
        }
        pages = next
        selectedPages = selection.intersection(next.map(\.id))
        if selectedPages.isEmpty, !next.isEmpty { selectedPages = [next[min(oldIndex, next.count-1)].id] }
        if focusedPage.map(selectedPages.contains) != true { focusedPage = selected.first?.id }
        pdfNote = "Страниц в документе · \(next.count)"
        checkpoint()
    }

    func undoPDF(redo: Bool = false) {
        guard task == nil else { return }
        if redo, let next = pdfRedo.popLast() {
            pdfUndo.append(pages)
            replacePages(next, selection: selectedPages, history: false)
        } else if !redo, let previous = pdfUndo.popLast() {
            pdfRedo.append(pages)
            replacePages(previous, selection: selectedPages, history: false)
        }
    }

    func clearPDF() {
        guard task == nil else { return }
        pdfUndo = []
        pdfRedo = []
        savedOrder = []
        replacePages([], selection: [], history: false)
    }

    func deletePages() {
        guard task == nil, !selected.isEmpty else { return }
        replacePages(pages.filter { !selectedPages.contains($0.id) }, selection: [])
    }

    func movePages(_ id: UUID, to target: UUID) {
        guard task == nil, let from = pages.firstIndex(where: { $0.id == id }),
              let to = pages.firstIndex(where: { $0.id == target }), from != to else { return }
        let ids = selectedPages.contains(id) ? selectedPages : [id]
        guard !ids.contains(target) else { return }
        var rest = pages.filter { !ids.contains($0.id) }
        guard let i = rest.firstIndex(where: { $0.id == target }) else { return }
        rest.insert(contentsOf: pages.filter { ids.contains($0.id) }, at: i + (from < to ? 1 : 0))
        replacePages(rest, selection: ids)
    }

    private func pdfWork<T>(_ title: String, _ work: @escaping () throws -> T, done: @escaping (T) -> Void) {
        guard task == nil else { return }
        task = title
        queue.async {
            let result = Result { try autoreleasepool(invoking: work) }
            DispatchQueue.main.async {
                self.task = nil
                do { done(try result.get()) } catch { self.report(error) }
            }
        }
    }

    func editPages(turns: Int = 0, crop: CGRect? = nil, duplicate: Bool = false) {
        let ids = selectedPages, before = pages
        guard !ids.isEmpty else { return }
        pdfWork("Обновление страниц…") {
            var next = [SheetPage](), changed = Set<UUID>()
            for page in before {
                if !ids.contains(page.id) { next.append(page); continue }
                if duplicate { next.append(page) }
                let new = try autoreleasepool { try page.edited(turns: turns, crop: crop) }
                next.append(new)
                changed.insert(new.id)
            }
            return (next, changed)
        } done: { self.replacePages($0.0, selection: $0.1) }
    }

    func importPages(_ urls: [URL], alternating: Bool = false, reverse: Bool = false) {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        let draft = draft
        pdfWork("Открытие страниц…") { try draft.load(urls) } done: { added in
            let next = alternating ? PDFTools.interleave(self.pages, added, reverse: reverse) : self.pages + added
            self.replacePages(next, selection: Set(added.prefix(1).map(\.id)))
        }
    }

    var chooseFiles: (String?) -> [URL] = { prompt in
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .tiff, .heic]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if let prompt { panel.prompt = prompt }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func openPDF(alternating: Bool = false, reverse: Bool = false) {
        let urls = chooseFiles(alternating ? "Чередовать" : "Добавить")
        importPages(urls, alternating: alternating, reverse: reverse)
    }

    func exportParts(mode: PDFSplit? = nil, value: String = "", format: String = "pdf") {
        let snapshot = mode == nil ? selected : pages
        guard !snapshot.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "Новая папка для экспорта"
        panel.nameFieldStringValue = mode == nil ? "Страницы" : "Части документа"
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pdfWork("Экспорт страниц…") {
            let groups = try mode.map { try PDFTools.split(snapshot, mode: $0, value: value) } ?? snapshot.map { [$0] }
            try PDFTools.batch(groups, at: url, format: format)
            return groups.count
        } done: { count in
            self.pdfNote = "Сохранено файлов · \(count)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @Published private(set) var tabs = [ScanTab]()
    @Published private(set) var activeID: UUID?
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private var recent = [UUID]()
    static let cacheLimit = 96 * 1024 * 1024

    // Активный кадр и вкладки с правками не входят в вытесняемый кэш.
    func trimCache(to budget: Int = Workspace.cacheLimit) {
        var remaining = budget
        let rank = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, $0) })
        let candidates = tabs.indices.filter { tabs[$0].id != activeID && tabs[$0].canUnload }
        for i in candidates.sorted(by: { rank[tabs[$0].id, default: -1] > rank[tabs[$1].id, default: -1] }) {
            let cost = tabs[i].cacheBytes
            if cost > remaining { tabs[i].unload() }
            else { remaining -= cost }
        }
    }

    func releaseMemory() {
        trimCache(to: 0)
        queue.async { [weak self] in self?.backend.stop() }
    }

    private func activate(_ id: UUID) {
        activeID = id
        recent.removeAll { $0 == id }
        recent.append(id)
        trimCache()
    }

    private var activeIndex: Int? { tabs.firstIndex { $0.id == activeID } }
    var active: ScanTab? { activeIndex.map { tabs[$0] } }
    var original: Frame? { active?.original }
    var edits: Edits { active?.edits ?? Edits() }
    var source: Frame? { active?.source }
    var output: Frame? { active?.output }
    var fraction: CGFloat {
        get { active?.fraction ?? 0.5 }
        set { if let i = activeIndex { tabs[i].fraction = newValue } }
    }
    var display: Display {
        get { active?.display ?? .original }
        set { if let i = activeIndex { tabs[i].display = newValue } }
    }
    @Published private var bedZoom: CGFloat = 1
    var zoom: CGFloat {
        get { showingBed ? bedZoom : active?.zoom ?? 1 }
        set {
            if showingBed { bedZoom = newValue }
            else if let i = activeIndex { tabs[i].zoom = newValue }
        }
    }
    @Published var cropping = false
    @Published var cropRect = CGRect.zero
    @Published var overview: Frame?
    @Published var showingBed = false
    @Published var selection = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @Published var profiles: ProfileLibrary {
        didSet {
            if let data = try? JSONEncoder().encode(profiles) { defaults?.set(data, forKey: ProfileLibrary.key) }
        }
    }
    @Published var paper = Paper.a4 { didSet { defaults?.set(paper.rawValue, forKey: "paper") } }
    @Published var dpi = 300 { didSet { defaults?.set(dpi, forKey: "dpi") } }
    @Published var filter = Filter.gray { didSet { defaults?.set(filter.rawValue, forKey: "filter") } }
    @Published var chainMode = false { didSet { defaults?.set(chainMode, forKey: "chainMode") } }
    @Published private(set) var chain: [FilterStep] = [.median, .clean, .binary] {
        didSet { defaults?.set(chain.map { Int($0.rawValue) }, forKey: "filterChain") }
    }
    var selectedSteps: [FilterStep] {
        chainMode ? chain : FilterStep.allCases.filter { $0.filter == filter }
    }
    var usesThreshold: Bool { chainMode ? chain.contains(.binary) : filter == .binary }
    var selectedThreshold: UInt8? { usesThreshold ? UInt8(threshold) : nil }
    var resultOutdated: Bool {
        guard !showingBed, let tab = active, tab.display != .original, tab.output != nil else { return false }
        return tab.outputColor != colorFilter || tab.outputSteps != selectedSteps || tab.outputThreshold != selectedThreshold
    }

    func setChain(_ steps: [FilterStep]) {
        guard !steps.isEmpty, steps.count <= FilterStep.maxCount, Set(steps).count == steps.count else { return }
        chain = steps
    }

    func toggleStep(_ step: FilterStep) {
        setChain(chain.contains(step) ? chain.filter { $0 != step } : chain + [step])
    }

    func moveStep(_ step: FilterStep, to target: FilterStep) {
        guard let i = chain.firstIndex(of: step), let j = chain.firstIndex(of: target), i != j else { return }
        var steps = chain
        steps.insert(steps.remove(at: i), at: j)
        setChain(steps)
    }

    @Published var threshold = 128.0 { didSet { defaults?.set(threshold, forKey: "threshold") } }
    @Published var native = false {
        didSet {
            defaults?.set(native, forKey: "native")
            if native { queue.async { self.backend.stop() } }
        }
    }
    let offline: Bool
    var engineName: String { native ? "Mac" : "FASM" }
    @Published var jobs = 4 { didSet { defaults?.set(jobs, forKey: "jobs") } }
    @Published var batch = [BatchItem]()
    @Published var batchOptions = BatchOptions()
    @Published var showBatch = false
    @Published var batchPaused = false
    @Published var batchStopping = false
    @Published var series = false
    var batchID = UUID()
    @Published var note = "Готово к работе"
    @Published var error: String?
    @Published var largePage: LargePage?
    @Published var book: BookSpread?
    @Published var review: PageReview?
    @Published var task: String?
    @Published var request: ScanRequest?
    @Published var lastFile: URL?
    let queue = DispatchQueue(label: "scanline.processing", qos: .userInitiated)
    let backend = Backend(binary: Bundle.main.resourceURL!.appendingPathComponent("server"))
    static let defaultFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Scanline", isDirectory: true)
    var visible: Frame? { showingBed ? overview : display == .filtered ? output : source }

    @Published var folder: URL {
        didSet { defaults?.set(folder, forKey: "scanFolder") }
    }
    private let defaults: UserDefaults?
    @Published var layout: StudioOptions {
        didSet {
            if let data = try? JSONEncoder().encode(layout) { defaults?.set(data,forKey: StudioOptions.key) }
        }
    }
    @Published var pdfCropping = false
    @Published var showPalette = false
    let isPrivate: Bool
    @Published private(set) var projectBusy = false
    private var projectCache: URL?

    init(defaults settings: UserDefaults = .standard, offline: Bool = false, privateMode: Bool = false) {
        self.offline = offline
        isPrivate = privateMode
        let stored = privateMode ? UserDefaults(suiteName: UUID().uuidString)! : settings
        defaults = privateMode ? nil : stored
        if privateMode { draft = PDFDraft(root: FileManager.default.temporaryDirectory) }
        layout = .read(stored)
        profiles = .read(stored)
        folder = stored.url(forKey: "scanFolder") ?? Self.defaultFolder
        _native = Published(initialValue: offline || stored.bool(forKey: "native"))
        chainMode = stored.bool(forKey: "chainMode")
        if let codes = stored.array(forKey: "filterChain") as? [Int] {
            let steps = codes.compactMap { UInt8(exactly: $0).flatMap(FilterStep.init(rawValue:)) }
            if steps.count == codes.count { setChain(steps) }
        }
        pressure.setEventHandler { [weak self] in self?.releaseMemory() }
        pressure.activate()
        if let f = Filter(rawValue: stored.string(forKey: "filter") ?? "") { filter = f }
        if let p = Paper(rawValue: stored.string(forKey: "paper") ?? ""), p != .custom { paper = p }
        let n = stored.integer(forKey: "jobs")
        if (1...8).contains(n) { jobs = n }
        let d = stored.integer(forKey: "dpi")
        if Scanner.resolutions.contains(d) { dpi = d }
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

    enum Step { case change, undo, redo }

    func undoEdit() {
        if let last = active?.history.last { apply(last, step: .undo) }
    }

    func redoEdit() {
        if let next = active?.future.last { apply(next, step: .redo) }
    }

    func apply(_ value: Edits, step: Step = .change) {
        guard let original, let id = activeID, task == nil, !showingBed else { return }
        cropping = false
        task = "Применение правок…"
        queue.async {
            let result = Result { try value.apply(to: original) }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    let frame = try result.get()
                    guard let i = self.tabs.firstIndex(where: { $0.id == id }) else { return }
                    self.tabs[i].apply(value, frame: frame, step: step)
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
        load(chooseFiles(nil))
    }

    func select(_ id: UUID, ready: (() -> Void)? = nil) {
        guard task == nil, !cropping, let tab = tabs.first(where: { $0.id == id }) else { return }
        if tab.source == nil {
            task = "Открытие снимка…"
            queue.async {
                let result = Result { () -> ScanTab in
                    var loaded = tab
                    try loaded.restore()
                    return loaded
                }
                DispatchQueue.main.async {
                    self.task = nil
                    guard let i = self.tabs.firstIndex(where: { $0.id == id }) else { return }
                    do {
                        self.tabs[i] = try result.get()
                        self.select(id, ready: ready)
                    } catch {
                        self.trimCache()
                        self.error = error.localizedDescription
                    }
                }
            }
            return
        }
        activate(id)
        showingBed = false
        lastFile = tab.lastFile
        note = tab.outputNote ?? tab.title
        ready?()
    }

    func cycle(_ delta: Int) {
        guard let i = activeIndex else { return }
        select(tabs[(i + delta + tabs.count) % tabs.count].id)
    }

    func move(_ id: UUID, to target: UUID) {
        guard task == nil, !cropping, id != target,
              let from = tabs.firstIndex(where: { $0.id == id }),
              let to = tabs.firstIndex(where: { $0.id == target }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: to)
    }

    func closeFile(_ id: UUID) {
        guard task == nil, !cropping, let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = activeID == id
        tabs.remove(at: i)
        recent.removeAll { $0 == id }
        guard wasActive else { return }
        activeID = nil
        lastFile = nil
        cropRect = .zero
        if tabs.isEmpty {
            showingBed = overview != nil
            note = "Файл закрыт"
        } else {
            select(tabs[min(i, tabs.count - 1)].id)
        }
    }

    func rename(_ id: UUID, stem: String) throws {
        guard task == nil, let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        let old = tabs[i].url
        let name = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure("Недопустимое имя файла") }
        var url = old.deletingLastPathComponent().appendingPathComponent(name)
        if !old.pathExtension.isEmpty { url.appendPathExtension(old.pathExtension) }
        guard url != old else { return }
        guard !FileManager.default.fileExists(atPath: url.path), !tabs.contains(where: { $0.url == url }) else {
            throw Failure("Файл с таким именем уже существует")
        }
        try FileManager.default.moveItem(at: old, to: url)
        tabs[i].url = url
        if tabs[i].lastFile == old { tabs[i].lastFile = url }
        if lastFile == old { lastFile = url }
        note = "Файл переименован"
    }

    func openPhoto(_ url: URL, frame: Frame) {
        let tab = ScanTab(url: url, frame: frame)
        tabs.append(tab)
        activate(tab.id)
        showingBed = false
    }

    func load(_ urls: [URL], button: EpsonButton? = nil, scanned: Bool = false) {
        guard !urls.isEmpty, task == nil, !cropping else { return }
        if urls.count == 1, let url = urls.first, ["tif","tiff"].contains(url.pathExtension.lowercased()),
           let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            openLarge(url)
            return
        }
        if urls.contains(where: { $0.pathExtension.lowercased() == "pdf" }) {
            showPages = true
            importPages(urls)
            return
        }
        var known = Set(tabs.map(\.url))
        let files = urls.map { $0.standardizedFileURL }
        let pending = files.filter { known.insert($0).inserted }
        task = "Открытие файлов…"
        queue.async {
            var allowance = 8 * 1024 * 1024
            let results = pending.map { url in
                Result { try autoreleasepool {
                    try ScanTab(file: url, allowance: &allowance, selected: url == files.last)
                } }
            }
            DispatchQueue.main.async {
                self.task = nil
                var failed = [String]()
                for (url, result) in zip(pending, results) {
                    switch result {
                    case .success(let tab): self.tabs.append(tab)
                    case .failure(let error): failed.append(url.lastPathComponent + " — " + error.localizedDescription)
                    }
                }
                if !failed.isEmpty { self.error = failed.joined(separator: "\n") }
                guard let tab = files.reversed().lazy.compactMap({ file in self.tabs.first { $0.url == file } }).first else {
                    self.note = "Не удалось открыть файлы"
                    return
                }
                let url = tab.url
                self.select(tab.id) {
                    self.didOpen(url, button: button, scanned: scanned)
                }
            }
        }
    }

    private func didOpen(_ url: URL, button: EpsonButton?, scanned: Bool) {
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
                self.error = "Нет почтовой программы. Скан сохранён в выбранной папке."
                return
            }
            service.perform(withItems: [url])
        default:
            if scanned, self.profile != nil {
                if self.colorFilter != .color { self.process() }
                else if self.exportFormat == .searchable { self.showOCR = true }
            }
        }
    }

    func capture(_ scanner: Scanner, overviewOnly: Bool, button: EpsonButton? = nil, bits: Int = 8) {
        let area = paper.rect(bed: scanner.bed, selection: selection)
        var strips = false
        do {
            if !overviewOnly {
                let bytes = try Frame.captureBytes(Int(ceil(area.width * CGFloat(dpi))),
                                                   Int(ceil(area.height * CGFloat(dpi))), bits: bits)
                strips = bits == 16 || bytes > limit
                if strips && (series || button != nil || batchActive) {
                    throw Failure("Для TIFF по полосам используй одиночное сканирование из приложения")
                }
            }
        } catch { report(error); return }
        scanner.capture(area: overviewOnly ? nil : area, dpi: dpi, folder: folder, bits: bits) { result in
            do {
                switch try result.get() {
                case .overview(let frame):
                    self.cropping = false
                    self.overview = frame
                    self.showingBed = true
                    self.zoom = 1
                    self.note = "Выдели нужную область мышью"
                case .file(let url):
                    if strips {
                        self.lastFile = url
                        self.openLarge(url)
                    } else if self.series && (button == nil || button == .start) {
                        self.enqueue(files: [url])
                    } else { self.load([url], button: button, scanned: true) }
                }
            } catch { self.report(error) }
        }
    }

    func autoEnhance() {
        guard task == nil, !showingBed, !cropping else { return }
        guard let info = active?.brightness else {
            analyze(.histogram, enhance: true)
            return
        }
        guard let choice = info.suggestion else {
            note = "Почти однородный кадр. Подбери фильтр вручную."
            return
        }
        chainMode = false
        filter = choice.filter
        process()
    }

    func analyze(_ mode: ScanRequest.Analysis, enhance: Bool = false) {
        guard let source, let id = activeID, task == nil, !showingBed, !cropping else { return }
        let job = ScanRequest()
        request = job
        task = "Анализ документа · \(engineName)…"
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: UInt8(jobs), job: job)
        queue.async {
            let result = Result { () throws -> ([Int], Int, Int) in
                let frame = try Edits().apply(to: source, maxSide: 1600)
                let values = try processor.analyze(frame, mode: mode)
                return (values, frame.w, frame.h)
            }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do {
                    try job.check()
                    let (v, width, height) = try result.get()
                    guard self.activeID == id, let i = self.activeIndex else { return }
                    if mode == .histogram {
                        let info = try Brightness(v, pixels: width * height)
                        self.tabs[i].brightness = info
                        self.note = "Превью · \(width) × \(height) · порог Оцу \(info.otsu)"
                        if enhance { self.autoEnhance() }
                        return
                    }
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
        guard let source, let id = activeID, task == nil, !showingBed, !cropping else { return }
        if colorFilter == .color {
            display = .original
            note = "Цветной снимок без фильтров"
            return
        }
        let job = ScanRequest()
        request = job
        task = "Подготовка RGB…"
        let mode = filter
        let color = colorFilter
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: UInt8(jobs), job: job)
        let steps = selectedSteps
        let t = selectedThreshold
        let title = chainMode ? steps.map(\.shortName).joined(separator: " → ") : mode.rawValue
        let summary = title + (t.map { " · порог \($0)" } ?? "") + " · " + engineName
        queue.async {
            let result = Result { () throws -> Frame in
                DispatchQueue.main.async { self.task = "Обработка · \(title)…" }
                return try processor.render(source, color: color, steps: steps, threshold: t)
            }
            DispatchQueue.main.async {
                self.task = nil
                self.request = nil
                do {
                    try job.check()
                    guard self.activeID == id, let i = self.activeIndex else { return }
                    self.tabs[i].output = try result.get()
                    self.tabs[i].outputNote = summary
                    self.tabs[i].outputColor = color
                    self.tabs[i].outputSteps = steps
                    self.tabs[i].outputThreshold = t
                    self.tabs[i].outputSaved = false
                    if self.fraction == 0 || self.fraction == 1 { self.fraction = 0.5 }
                    self.showingBed = false
                    self.display = .compare
                    self.note = summary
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
                    let page = try item.get()
                    self.replacePages(self.pages + [page], selection: [page.id])
                    self.note = "Добавлена страница №\(self.pages.count)"
                } catch { self.report(error) }
            }
        }
    }

    func savePDF(extract: Bool = false, compress: Bool = false) {
        let snapshot = extract ? selected : pages
        guard !snapshot.isEmpty else { return }
        let panel = NSSavePanel()
        panel.directoryURL = folder
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = extract ? "Выбранные страницы.pdf" : "Документ.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pdfWork("Экспорт PDF…") {
            try PDFDraft.export(snapshot, to: url, compress: compress)
        } done: { _ in
            if !extract {
                self.savedOrder = snapshot.map(\.id)
                self.checkpoint()
            }
            self.lastFile = url
            self.pdfNote = "Сохранено · " + url.lastPathComponent
        }
    }

    func save() {
        guard task == nil, !showingBed, let tab = active else { return }
        let format = exportFormat
        if format == .searchable { showOCR = true; return }
        let panel = NSSavePanel()
        panel.directoryURL = folder
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = profile?.filename(in: folder) ?? tab.url.deletingPathExtension().lastPathComponent
            + (display == .original ? (edits == Edits() ? "-original.png" : "-edit.png") : "-result.png")
        if panel.runModal() == .OK, let url = panel.url, activeID == tab.id { exportFrame(to: url, format: format) }
    }

    func savePNG(to url: URL) { exportFrame(to: url, format: .png) }

    func exportFrame(to url: URL, format: ProfileOutput) {
        guard task == nil, !showingBed, let tab = active else { return }
        let filtered = tab.display != .original
        guard let frame = filtered ? tab.output : tab.source else { return }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            error = "Файл уже существует. Выбери другое имя, чтобы сохранить обе версии."
            return
        }
        guard format != .searchable else { showOCR = true; return }
        task = "Экспорт " + format.rawValue + "…"
        queue.async {
            let result = Result {
                if let image = format.image { try frame.save(url, format: image) }
                else {
                    let file = PDFDraft(root: FileManager.default.temporaryDirectory)
                    defer { file.clean() }
                    try PDFDraft.export([file.snapshot(frame)], to: url)
                }
            }
            DispatchQueue.main.async {
                self.task = nil
                do {
                    try result.get()
                    if let i = self.tabs.firstIndex(where: { $0.id == tab.id }) {
                        self.tabs[i].lastFile = url
                        if filtered { self.tabs[i].outputSaved = true }
                        else { self.tabs[i].savedEdits = tab.edits }
                    }
                    self.lastFile = url
                    self.note = format.rawValue + " сохранён"
                } catch { self.report(error) }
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
                guard let restored = try? saved.restore(), !restored.isEmpty else {
                    error = "Не удалось прочитать все страницы. Черновик оставлен на диске."
                    return
                }
                draft = saved
                replacePages(restored, selection: [restored[0].id], history: false)
                pdfNote = "Восстановлено страниц · \(pages.count)"
                showPages = true
                return
            case .alertThirdButtonReturn: saved.clean()
            default: return
            }
        }
    }

    func suspend() {
        trimCache(to: 0)
        if batchActive { batchPaused = true }
        request?.cancel()
        backend.interrupt()
        queue.async { self.backend.stop() }
    }

    func shutdown() {
        pressure.cancel()
        backend.interrupt()
        if batchActive { cancelBatch() }
        request?.cancel()
        queue.sync { self.backend.stop(); self.draft.clean(); self.clearCache() }
    }
}

extension Workspace {
    var hasProject: Bool { !tabs.isEmpty || !batch.isEmpty || canClearPDF }
    var canSaveProject: Bool {
        hasProject && !projectBusy && !cropping && request == nil && (task == nil || batchPaused)
    }

    func saveProject(_ url: URL) {
        guard canSaveProject else { return }
        let snapshot = ProjectSnapshot(self)
        let previous = task
        let job = ScanRequest()
        request = job
        projectBusy = true
        task = "Сохранение проекта…"
        queue.async {
            let result = Result { try snapshot.write(to: url, job: job) }
            DispatchQueue.main.async {
                self.projectBusy = false
                self.request = nil
                self.task = previous
                do { try result.get(); self.note = "Проект сохранён · \(url.lastPathComponent)" }
                catch { self.report(error) }
            }
        }
    }

    func loadProject(_ url: URL) {
        guard !hasProject, task == nil, !cropping else {
            error = "Сначала сохрани и закрой текущий проект"
            return
        }
        let job = ScanRequest()
        request = job
        projectBusy = true
        task = "Восстановление проекта…"
        let target = folder, local = native
        queue.async {
            let result = Result {
                try RestoredProject.read(url, folder: target, native: local, temporary: self.isPrivate, job: job)
            }
            DispatchQueue.main.async {
                self.projectBusy = false
                self.request = nil
                self.task = nil
                do {
                    let project = try result.get()
                    do { try job.check() } catch { project.clean(); throw error }
                    self.draft.clean()
                    self.clearCache()
                    self.projectCache = project.cache
                    self.draft = project.draft
                    self.recent.removeAll()
                    self.tabs = project.tabs
                    self.activeID = project.activeID
                    self.lastFile = self.active?.url
                    self.showingBed = false
                    self.pdfUndo = project.undo
                    self.pdfRedo = project.redo
                    self.savedOrder = []
                    self.replacePages(project.pages, selection: project.selection, history: false)
                    self.batch = project.batch
                    self.batchOptions = project.options
                    self.batchPaused = self.batchActive
                    self.showBatch = !self.batch.isEmpty
                    self.showPages = project.showPages && !self.batchActive
                    if self.batchPaused { self.task = "Очередь на паузе" }
                    self.note = "Проект восстановлен"
                    self.series = false
                } catch { self.report(error) }
            }
        }
    }

    private func clearCache() {
        if let projectCache { try? FileManager.default.removeItem(at: projectCache) }
        projectCache = nil
    }

    var canCloseProject: Bool {
        !projectBusy && !cropping && !pdfCropping && request == nil && !batchStopping &&
        (batchActive ? batchPaused : task == nil)
    }

    func closeProject() {
        guard canCloseProject else { return }
        if batchActive { cancelBatch() }
        clearPDF()
        draft.clean()
        draft = PDFDraft(root: isPrivate ? FileManager.default.temporaryDirectory : PDFDraft.root)
        clearBatch()
        clearCache()
        recent.removeAll()
        tabs.removeAll()
        activeID = nil
        lastFile = nil
        overview = nil
        showingBed = false
        showPages = false
        showBatch = false
        series = false
        note = "Проект закрыт"
    }
}
