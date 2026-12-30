import SwiftUI
import UniformTypeIdentifiers

struct BatchOptions: Codable {
    var bounds = false
    var deskew = false
    var skipBlank = true
    var png = false
}

struct BatchItem: Identifiable {
    enum Status: String, Codable {
        case waiting = "Ожидание"
        case running = "Обработка"
        case done = "Готово"
        case blank = "Пустой лист"
        case failed = "Ошибка"
        case cancelled = "Отменено"
    }

    let id = UUID()
    let number: Int
    let url: URL
    let tabID: UUID?
    let edits: Edits?
    let steps: [FilterStep]
    let threshold: UInt8?
    let jobs: UInt8
    let destination: URL?
    var options: BatchOptions
    var native = false
    var color: Filter?
    var photo: PhotoExport?
    var status = Status.waiting
    var detail = ""
    var pageSource: UUID?
    var elapsed: TimeInterval = 0

    var canRetry: Bool { status == .failed || status == .blank || status == .cancelled }
    var recipe: String {
        if let photo { return photo.amount > 0 ? "Фото · восстановление цвета" : "Фото · RGB" }
        if let color { return color.rawValue }
        return steps.isEmpty ? "Серый" : steps.map(\.shortName).joined(separator: " → ")
    }

    enum ResultPage {
        case blank
        case page(SheetPage)
        case png(URL)
        case photo(URL, Frame?)
    }

    private func prepare(_ source: Frame, processor: ImageProcessor) throws -> Frame? {
        guard options.skipBlank || options.bounds || options.deskew else { return source }
        let preview = try Edits().apply(to: source, maxSide: 1600)
        let info = try processor.analyze(preview, mode: .page)
        if options.skipBlank && info[5] == 1 { return nil }
        var result = source
        if options.bounds, info[0] >= 0, info[1] >= 0, info[2] <= preview.w, info[3] <= preview.h,
           info[2]-info[0] >= 8, info[3]-info[1] >= 8 {
            let w = CGFloat(preview.w), h = CGFloat(preview.h)
            let rect = CGRect(x: CGFloat(info[0])/w, y: CGFloat(info[1])/h,
                              width: CGFloat(info[2]-info[0])/w, height: CGFloat(info[3]-info[1])/h)
            var trim = Edits()
            trim.trim(rect.insetBy(dx: -0.01, dy: -0.01).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
            result = try trim.apply(to: source)
        }
        if options.deskew, (-90...90).contains(info[4]), info[4] != 0 {
            var turn = Edits()
            turn.angle = atan(Double(info[4]) / 512)
            result = try turn.apply(to: result)
        }
        return result
    }

    func run(frame: Frame?, job: ScanRequest, backend: Backend, draft: PDFDraft) throws -> ResultPage {
        try job.check()
        let input = try frame ?? Frame.load(url)
        if let photo, let destination {
            guard !native || photo.amount == 0 else { throw Failure("Восстановление цвета требует FASM") }
            let output = try photo.render(input, backend: backend, job: job, jobs: jobs)
            try job.check()
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try output.save(destination, format: photo.format)
            return .photo(destination, photo.openTab ? try? Frame.load(destination) : nil)
        }
        let processor = ImageProcessor(backend: native ? nil : backend, jobs: jobs, job: job)
        guard let source = try prepare(input, processor: processor) else { return .blank }
        let output = try processor.render(source, color: color, steps: steps, threshold: threshold, batch: true)
        try job.check()
        if let destination {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try output.save(destination)
            return .png(destination)
        }
        return .page(try draft.snapshot(output))
    }
}

extension Workspace {
    var batchPending: Int { batch.filter { $0.status == .waiting || $0.status == .running }.count }
    var batchActive: Bool { batchPending > 0 }
    var batchETA: Int? {
        let times = batch.filter { $0.status == .done }.map(\.elapsed)
        guard !times.isEmpty, batchActive, !batchPaused else { return nil }
        return max(1, Int((times.reduce(0, +) / Double(times.count) * Double(batchPending)).rounded()))
    }

    func chooseBatch(folderOnly: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folderOnly
        panel.canChooseFiles = !folderOnly
        panel.allowsMultipleSelection = !folderOnly
        if !folderOnly { panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic] }
        panel.prompt = "В очередь"
        guard panel.runModal() == .OK else { return }
        if folderOnly, let dir = panel.url {
            do {
                let urls = try Self.batchFiles(in: dir)
                guard !urls.isEmpty else { throw Failure("В папке нет подходящих снимков") }
                enqueue(files: urls)
            } catch { report(error) }
        } else { enqueue(files: panel.urls) }
    }

    static func batchFiles(in dir: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
            .filter { url in
                guard ["tif", "tiff", "jpg", "jpeg", "png", "heic"].contains(url.pathExtension.lowercased()),
                      let info = try? url.resourceValues(forKeys: Set(keys)) else { return false }
                return info.isRegularFile == true && info.isSymbolicLink != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func enqueue(files: [URL] = [], tabs chosen: [ScanTab] = []) {
        let running = batchActive
        guard task == nil || running, !batchStopping, !cropping, !files.isEmpty || !chosen.isEmpty else { return }
        let steps = selectedSteps
        let input = files.map { ($0, nil as ScanTab?) } + chosen.map { ($0.url, Optional($0)) }
        for (url, tab) in input {
            let number = batch.count + 1
            let name = String(format: "Page-%04d.png", number)
            let dest = batchOptions.png ? folder.appendingPathComponent("Batch-" + batchID.uuidString).appendingPathComponent(name) : nil
            batch.append(BatchItem(number: number, url: url, tabID: tab?.id, edits: tab?.edits,
                                   steps: steps, threshold: selectedThreshold,
                                   jobs: UInt8(jobs), destination: dest, options: batchOptions, native: native, color: colorFilter))
        }
        showBatch = true
        guard !running else { return }
        batchPaused = false
        nextPage()
    }

    func enqueuePhotos(_ boxes: [PhotoBox], amount: Double, format: PhotoFormat, openTabs: Bool, folder: URL) {
        guard task == nil, !batchActive, !cropping, let tab = active else { return }
        let chosen = boxes.filter(\.included)
        guard !chosen.isEmpty else { return }
        let pixels = chosen.reduce(0.0) { $0 + $1.size.width.rounded() * $1.size.height.rounded() }
        guard !openTabs || pixels * 4 <= 512 * 1024 * 1024 else {
            error = "Для вкладок потребуется больше 512 МиБ. Сними флажок «Открыть во вкладках» или выбери меньше фото."
            return
        }
        let urls = chosen.indices.map { folder.appendingPathComponent(String(format: "Photo-%04d.", $0+1) + format.fileExtension) }
        guard !urls.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            error = "В папке уже есть файлы с такими именами. Выбери другую папку."
            return
        }
        for (box, url) in zip(chosen, urls) {
            let photo = PhotoExport(box: box, amount: amount, format: format, openTab: openTabs)
            batch.append(BatchItem(number: batch.count+1, url: tab.url, tabID: tab.id, edits: tab.edits,
                                   steps: [], threshold: nil, jobs: UInt8(jobs), destination: url,
                                   options: BatchOptions(), native: native, photo: photo))
        }
        showBatch = true
        batchPaused = false
        nextPage()
    }

    func retryBatch(_ id: UUID? = nil) {
        guard task == nil, !batchActive, !cropping else { return }
        for i in batch.indices where batch[i].canRetry {
            if let id {
                guard batch[i].id == id else { continue }
            } else if batch[i].status != .failed { continue }
            if batch[i].status == .blank { batch[i].options.skipBlank = false }
            batch[i].native = native
            batch[i].status = .waiting
            batch[i].detail = ""
        }
        if batchActive { nextPage() }
    }

    func clearBatch() {
        guard !batchActive else { return }
        batch.removeAll()
        batchID = UUID()
    }

    func pauseBatch() {
        guard batchActive, !batchStopping else { return }
        batchPaused.toggle()
        if !batchPaused && request == nil { nextPage() }
    }

    func cancelBatch() {
        guard batchActive else { return }
        for i in batch.indices where batch[i].status == .waiting { batch[i].status = .cancelled }
        batchPaused = false
        if let request {
            batchStopping = true
            request.cancel()
        } else { finishBatch() }
    }

    private func finishBatch() {
        task = nil
        batchStopping = false
        batchPaused = false
        let done = batch.filter { $0.status == .done }.count
        note = "Очередь · готово \(done) из \(batch.count)"
    }

    private func nextPage() {
        guard let i = batch.firstIndex(where: { $0.status == .waiting }) else { finishBatch(); return }
        guard !batchPaused else { task = "Очередь на паузе"; return }
        let item = batch[i]
        let tab = item.tabID.flatMap { id in tabs.first { $0.id == id } }
        let job = ScanRequest()
        request = job
        batch[i].status = .running
        task = "Очередь · \(item.number) / \(batch.count)"
        let start = ProcessInfo.processInfo.systemUptime
        let draft = draft
        queue.async {
            let result = Result {
                try autoreleasepool {
                    if item.tabID != nil && (tab == nil || tab?.edits != item.edits) {
                        throw Failure("Вкладка закрыта или изменена. Добавь снимок заново.")
                    }
                    return try item.run(frame: tab?.readSource(), job: job, backend: self.backend, draft: draft)
                }
            }
            DispatchQueue.main.async {
                guard self.request === job else { return }
                self.request = nil
                self.batch[i].elapsed = ProcessInfo.processInfo.systemUptime - start
                do {
                    switch try result.get() {
                    case .blank:
                        self.batch[i].status = .blank
                    case .png(let url):
                        self.lastFile = url
                        self.batch[i].status = .done
                    case .photo(let url, let frame):
                        if let frame { self.openPhoto(url, frame: frame) }
                        else if item.photo?.openTab == true { self.batch[i].detail = "Сохранено, не удалось открыть" }
                        self.lastFile = url
                        self.batch[i].status = .done
                    case .page(let page):
                        // При обрезке и повороте меняется id страницы, но не её исходник.
                        var next = self.pages
                        let later = Set(self.batch.dropFirst(i+1).compactMap(\.pageSource))
                        let index = next.firstIndex { later.contains($0.record.source) } ?? next.count
                        next.insert(page, at: index)
                        self.replacePages(next, selection: [page.id])
                        self.batch[i].pageSource = page.record.source
                        self.batch[i].status = .done
                    }
                } catch {
                    if (try? job.check()) == nil {
                        self.batch[i].status = self.batchStopping ? .cancelled : .waiting
                    } else {
                        self.batch[i].status = .failed
                        self.batch[i].detail = error.localizedDescription
                    }
                }
                self.nextPage()
            }
        }
    }
}
