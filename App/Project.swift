import AppKit

private let corrupt = Failure("Проект повреждён или создан в другой версии Scanline")

private extension Edits {
    func validate() throws {
        guard (0...3).contains(turns), abs(angle) < 1000,
              [color.brightness,color.contrast,color.saturation,color.warmth].allSatisfy({ abs($0) <= 200 })
        else { throw corrupt }
        if let crop {
            guard crop.width > 0, crop.height > 0, crop.minX >= 0, crop.minY >= 0,
                  crop.maxX <= 1.000001, crop.maxY <= 1.000001 else { throw corrupt }
        }
    }
}

private struct SavedTab: Codable {
    let name: String
    let edits, saved: Edits
    let undo, redo: [Edits]
    let output, outputSaved: Bool
    let color: Filter?
    let steps: [FilterStep]
    let threshold: UInt8?
    let display: Display
    let fraction, zoom: Double

    init(_ tab: ScanTab) {
        name = tab.title
        edits = tab.edits
        saved = tab.savedEdits
        undo = tab.history
        redo = tab.future
        output = tab.output != nil
        outputSaved = tab.outputSaved
        color = tab.outputColor
        steps = tab.outputSteps
        threshold = tab.outputThreshold
        display = tab.display
        fraction = tab.fraction
        zoom = tab.zoom
    }
}

private struct SavedJob: Codable {
    let status: BatchItem.Status
    let tab: Int?
    let steps: [FilterStep]
    let threshold: UInt8?
    let jobs: UInt8
    let options: BatchOptions
    let native: Bool
    let color: Filter?
    let photo: PhotoExport?
    let pageSource: UUID?
}

private struct ProjectIndex: Codable {
    let version: Int
    let tabs: [SavedTab]
    let current: Int?
    let batch: [SavedJob]
    let options: BatchOptions
    let pages: [PageRecord]
    let undo, redo: [[PageRecord]]
    let selection: Set<UUID>
    let showPages: Bool
}

struct ProjectSnapshot {
    let tabs: [ScanTab]
    let current: Int?
    let pages: [SheetPage]
    let undo, redo: [[SheetPage]]
    let selection: Set<UUID>
    let showPages: Bool
    let batch: [BatchItem]
    let options: BatchOptions

    init(_ model: Workspace) {
        tabs = model.tabs
        current = model.tabs.firstIndex { $0.id == model.activeID }
        pages = model.pages
        undo = model.pdfUndo
        redo = model.pdfRedo
        selection = model.selectedPages
        showPages = model.showPages
        batch = model.batch
        options = model.batchOptions
    }

    func write(to url: URL, job: ScanRequest) throws {
        let fm = FileManager.default
        guard url.isFileURL, url.pathExtension == "scanline", !fm.fileExists(atPath: url.path) else { throw Failure("Выбери новое имя проекта") }
        let folder = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).scanline")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        for (i,tab) in tabs.enumerated() {
            try job.check()
            try autoreleasepool { try tab.readOriginal().save(folder.appendingPathComponent("tab-\(i).png")) }
            try tab.output?.save(folder.appendingPathComponent("result-\(i).png"))
        }
        var entries = [SavedJob]()
        for (i,item) in batch.enumerated() {
            try job.check()
            let index = tabs.firstIndex { $0.id == item.tabID }
            guard item.status != .running else { throw Failure("Поставь очередь на паузу и дождись конца листа") }
            if item.status != .done {
                if let index {
                    guard tabs[index].edits == item.edits else { throw Failure("Изменён снимок из очереди") }
                } else {
                    guard item.tabID == nil else { throw Failure("Закрыта вкладка из очереди") }
                    try autoreleasepool {
                        try Frame.load(item.url).save(folder.appendingPathComponent("job-\(i).png"))
                    }
                }
            }
            entries.append(SavedJob(status: item.status, tab: index, steps: item.steps, threshold: item.threshold,
                                    jobs: item.jobs, options: item.options, native: item.native, color: item.color,
                                    photo: item.photo, pageSource: item.pageSource))
        }
        var copied = Set<UUID>()
        for page in pages + (undo + redo).flatMap({ $0 }) where copied.insert(page.record.source).inserted {
            try job.check()
            try fm.copyItem(at: page.file, to: page.record.url(in: folder))
        }
        let index = ProjectIndex(version: 1, tabs: tabs.map(SavedTab.init), current: current, batch: entries,
                                 options: options, pages: pages.map(\.record), undo: undo.map { $0.map(\.record) },
                                 redo: redo.map { $0.map(\.record) }, selection: selection, showPages: showPages)
        let data = try JSONEncoder().encode(index)
        guard data.count <= 16*1024*1024 else { throw Failure("Слишком большая история проекта") }
        try data.write(to: folder.appendingPathComponent("project.json"), options: .withoutOverwriting)
        try job.check()
        try fm.moveItem(at: folder, to: url)
    }
}

// Читаем файлы только под фиксированными именами. Проект не задаёт путь для записи.
struct RestoredProject {
    let cache: URL
    let draft: PDFDraft
    var tabs = [ScanTab]()
    var activeID: UUID?
    var pages = [SheetPage]()
    var undo = [[SheetPage]]()
    var redo = [[SheetPage]]()
    var selection = Set<UUID>()
    var showPages = false
    var batch = [BatchItem]()
    var options = BatchOptions()

    func clean() {
        draft.clean()
        try? FileManager.default.removeItem(at: cache)
    }

    static func read(_ url: URL, folder: URL, native: Bool, temporary: Bool, job: ScanRequest) throws -> RestoredProject {
        let fm = FileManager.default
        guard url.isFileURL, url.pathExtension == "scanline" else { throw corrupt }
        let info = try url.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw corrupt }
        func file(_ name: String, maxSize: Int = 3*1024*1024*1024) throws -> URL {
            try job.check()
            let path = url.appendingPathComponent(name)
            let props = try path.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard props.isRegularFile == true, props.isSymbolicLink != true, let size = props.fileSize,
                  size > 0, size <= maxSize else { throw corrupt }
            return path
        }
        let manifest = try file("project.json", maxSize: 16*1024*1024)
        let index = try JSONDecoder().decode(ProjectIndex.self, from: Data(contentsOf: manifest))
        guard index.version == 1, index.undo.count <= 20, index.redo.count <= 20,
              index.current.map(index.tabs.indices.contains) ?? index.tabs.isEmpty else { throw corrupt }
        let cache = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: cache, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var restored = RestoredProject(cache: cache, draft: PDFDraft(root: temporary ? cache : PDFDraft.root))
        var complete = false
        defer { if !complete { restored.clean() } }
        for (i,saved) in index.tabs.enumerated() {
            guard !saved.name.isEmpty, saved.name != ".", saved.name != "..", !saved.name.contains("/"),
                  !saved.name.contains(":"), !saved.name.contains("\0"), (0...1).contains(saved.fraction),
                  (1...6).contains(saved.zoom), saved.output || saved.display == .original else { throw corrupt }
            for edit in saved.undo + saved.redo + [saved.edits,saved.saved] { try edit.validate() }
            let root = cache.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: root, withIntermediateDirectories: false)
            let name = (saved.name as NSString).deletingPathExtension + ".png"
            let copy = root.appendingPathComponent(name)
            try fm.copyItem(at: file("tab-\(i).png"), to: copy)
            let frame = try Frame.load(copy)
            var tab = ScanTab(url: copy, frame: frame)
            tab.source = try saved.edits.apply(to: frame)
            tab.edits = saved.edits
            tab.savedEdits = saved.saved
            tab.history = Array(saved.undo.suffix(ScanTab.historyLimit))
            tab.future = Array(saved.redo.suffix(ScanTab.historyLimit))
            if saved.output {
                let output = try Frame.load(file("result-\(i).png"))
                guard output.w == tab.source?.w, output.h == tab.source?.h else { throw corrupt }
                tab.output = output
                tab.outputSaved = saved.outputSaved
                tab.outputColor = saved.color
                tab.outputSteps = saved.steps
                tab.outputThreshold = saved.threshold
                tab.outputNote = "Результат из проекта"
            }
            tab.display = saved.display
            tab.fraction = saved.fraction
            tab.zoom = saved.zoom
            if index.current != i { tab.unload() }
            restored.tabs.append(tab)
            if index.current == i { restored.activeID = tab.id }
        }
        let groups = [index.pages] + index.undo + index.redo
        let doc = try restored.draft.importHistory(groups, from: url, job: job)
        restored.pages = doc[0]
        restored.undo = Array(doc.dropFirst().prefix(index.undo.count))
        restored.redo = Array(doc.suffix(index.redo.count))
        restored.selection = index.selection
        restored.showPages = index.showPages
        restored.options = index.options
        let destination = folder.appendingPathComponent("Batch-" + UUID().uuidString)
        for (i,item) in index.batch.enumerated() {
            try job.check()
            guard item.status != .running, (1...8).contains(item.jobs),
                  item.steps.count <= FilterStep.maxCount, Set(item.steps).count == item.steps.count,
                  item.steps.contains(.binary) == (item.threshold != nil),
                  item.tab.map(restored.tabs.indices.contains) ?? true else { throw corrupt }
            if let photo = item.photo {
                let box = photo.box
                guard (0...1).contains(photo.amount), (1...100000).contains(box.size.width),
                      (1...100000).contains(box.size.height), abs(box.center.x) <= 100000,
                      abs(box.center.y) <= 100000, abs(box.degrees) <= 360 else { throw corrupt }
            }
            let tab = item.tab.map { restored.tabs[$0] }
            let input = cache.appendingPathComponent("job-\(i).png")
            if tab == nil && item.status != .done { try fm.copyItem(at: file(input.lastPathComponent), to: input) }
            let ext = item.photo?.format.fileExtension ?? "png"
            let path = destination.appendingPathComponent(String(format: "Page-%04d.",i+1)+ext)
            let output = item.options.png || item.photo != nil ? path : nil
            let row = BatchItem(number: i+1, url: tab?.url ?? input, tabID: tab?.id, edits: tab?.edits,
                                steps: item.steps, threshold: item.threshold, jobs: item.jobs,
                                destination: output, options: item.options, native: native || item.native,
                                color: item.color, photo: item.photo, status: item.status,
                                detail: item.status == .done ? "Уже экспортировано до сохранения проекта" : "",
                                pageSource: item.pageSource)
            restored.batch.append(row)
        }
        try job.check()
        complete = true
        return restored
    }
}
