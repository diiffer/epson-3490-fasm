import Foundation
import ImageIO
import Darwin

// Сравниваем версии файла до копирования и перед выдачей результатов.
private struct FileStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let bytes: off_t
    let seconds: Int
    let nanos: Int

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path,&info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        bytes = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
}

struct Automation {
    static let usage = """
    Scanline --cli profiles
    Scanline --cli file ФАЙЛ ПАПКА ПРОФИЛЬ [--formats png,jpg,tiff,pdf,ocr] [--ocr-name] [--fasm]
    Scanline --cli watch ПАПКА ПАПКА_РЕЗУЛЬТАТОВ ПРОФИЛЬ [те же параметры]
    Папки должны существовать. watch читает также уже имеющиеся файлы. Ctrl+C для остановки.
    """
    static let types = ["png","tif","tiff","jpg","jpeg","heic"]
    let profile: ScanProfile
    let formats: [ProfileOutput]
    let folder: URL
    let ocrName: Bool
    let backend: Backend?
    let job: ScanRequest

    static func slug(_ text: String) -> String? {
        let words = text.prefix(128).split { !$0.isLetter && !$0.isNumber }
        let name = String(words.joined(separator:"-").prefix(40))
        return name.isEmpty || name.utf8.count > 120 ? nil : name
    }

    private func export(_ input: URL, version: FileStamp) throws {
        let fm = FileManager.default
        try job.check()
        let stage = folder.appendingPathComponent(".scanline-" + UUID().uuidString)
        try fm.createDirectory(at: stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at: stage) }
        let copy = stage.appendingPathComponent("source." + input.pathExtension)
        try fm.copyItem(at:input,to:copy)
        guard FileStamp(copy)?.bytes == version.bytes, FileStamp(input) == version,
              let src = CGImageSourceCreateWithURL(copy as CFURL,nil),
              CGImageSourceGetCount(src) == 1, CGImageSourceGetStatus(src) == .statusComplete else {
            throw Failure("Нужен целый одностраничный снимок.")
        }
        // ImageIO иногда декодирует превью даже при недостающем конце файла.
        let ext = input.pathExtension.lowercased()
        if ["png","jpg","jpeg"].contains(ext) {
            let trailer: [UInt8] = ext == "png" ? [0,0,0,0,73,69,78,68,174,66,96,130] : [255,217]
            let reader = try FileHandle(forReadingFrom:copy)
            defer { try? reader.close() }
            guard version.bytes >= Int64(trailer.count) else { throw Failure("Файл ещё не дописан.") }
            try reader.seek(toOffset:UInt64(version.bytes)-UInt64(trailer.count))
            guard try reader.read(upToCount:trailer.count) == Data(trailer) else { throw Failure("Проверь конец файла.") }
        }
        let frame = try Frame.load(copy)
        try job.check()
        let jobs = UInt8(profile.jobs)
        let processor = ImageProcessor(backend:backend,jobs:jobs,job:job)
        let steps = profile.chain.isEmpty ? FilterStep.allCases.filter { $0.filter == profile.filter } : profile.chain
        let color: Filter? = profile.chain.isEmpty ? profile.filter : nil
        let result = try processor.render(frame,color:color,steps:steps,
                                          threshold:steps.contains(.binary) ? UInt8(profile.threshold) : nil,batch:true)
        var pages = [OCRPage]()
        if ocrName || formats.contains(.searchable) {
            pages = try OCR.recognize([.image(result)],language:.both,backend:backend,jobs:jobs,job:job)
        }
        let name = ocrName ? Self.slug(pages.first?.lines.first?.text ?? "") : nil
        let date = Date()
        var files = [URL]()
        for format in formats {
            try job.check()
            let file = stage.appendingPathComponent("result." + format.suffix)
            if let image = format.image {
                try result.save(file,format:image)
            } else if format == .searchable {
                try SearchablePDF.export(pages,to:file,check:job.check)
            } else {
                let draft = PDFDraft(root:stage)
                defer { draft.clean() }
                try PDFDraft.export([draft.snapshot(result)],to:file)
            }
            files.append(file)
        }
        for n in 1...9999 {
            try job.check()
            var stem = name ?? profile.stem(number:n,date:date)
            if n > 1 && (name != nil || !profile.pattern.contains("{n}")) { stem += "-\(n)" }
            let targets = formats.map { folder.appendingPathComponent(stem + "." + $0.suffix) }
            guard !targets.contains(where:{ fm.fileExists(atPath:$0.path) }) else { continue }
            guard FileStamp(input) == version else { throw Failure("Исходник изменился.") }
            // Переименование с RENAME_EXCL исключает перезапись при одновременном запуске.
            var written = [(URL,URL,FileStamp)]()
            var collision = false
            do {
                for (file,target) in zip(files,targets) {
                    try job.check()
                    guard let stamp = FileStamp(file) else { throw Failure("Временный файл недоступен.") }
                    guard renamex_np(file.path,target.path,UInt32(RENAME_EXCL)) == 0 else {
                        collision = errno == EEXIST
                        throw Failure("Ошибка размещения результата. Проверь свободное место и права.")
                    }
                    written.append((file,target,stamp))
                }
                return
            } catch {
                // Вернуть уже выданные форматы в staging, не трогая чужие файлы.
                for (file,target,stamp) in written {
                    guard FileStamp(target) == stamp,
                          renamex_np(target.path,file.path,UInt32(RENAME_EXCL)) == 0 else {
                        collision = false
                        continue
                    }
                }
                if collision { continue }
                throw error
            }
        }
        throw Failure("Свободных номеров не осталось.")
    }

    private struct Observation {
        let version: FileStamp
        var stable = 0
        var attempted = false
    }

    private func watch(_ source: URL, inputID: stat, outputID: stat) throws {
        func checkFolders() throws {
            for (url,original) in [(source,inputID),(folder,outputID)] {
                var current = stat()
                guard lstat(url.path,&current) == 0, current.st_mode & S_IFMT == S_IFDIR,
                      current.st_dev == original.st_dev, current.st_ino == original.st_ino else {
                    throw Failure("Одна из папок заменена. Наблюдение остановлено.")
                }
            }
        }
        var seen = [URL:Observation]()
        let fm = FileManager.default
        while true {
            try job.check()
            try checkFolders()
            let inputs = try fm.contentsOfDirectory(at:source,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            var next = [URL:Observation]()
            for url in inputs where Self.types.contains(url.pathExtension.lowercased()) {
                try job.check()
                guard let stamp = FileStamp(url) else { continue }
                var item = seen[url] ?? Observation(version:stamp)
                if stamp != item.version { item = Observation(version:stamp) }
                else if !item.attempted, seen[url] != nil {
                    item.stable += 1
                    if item.stable >= 3 {
                        try checkFolders()
                        do {
                            try autoreleasepool { try export(url,version:stamp) }
                            print("Готово.")
                        } catch is CancellationError { throw CancellationError() }
                        catch { fputs("Файл пропущен до следующего изменения.\n",stderr) }
                        item.attempted = true
                    }
                }
                next[url] = item
            }
            seen = next
            Thread.sleep(forTimeInterval:0.5)
        }
    }

    static func run(_ args: [String], job: ScanRequest, library: ProfileLibrary) throws {
        if args == ["profiles"] {
            for item in library.all { print(item.id,item.name,item.output.rawValue,separator:"\t") }
            return
        }
        guard args.count >= 4, ["file","watch"].contains(args[0]),
              let profile = library.all.first(where:{ $0.id == args[3] || $0.name == args[3] }) else {
            throw Failure(usage)
        }
        try profile.validate()
        let input = URL(fileURLWithPath:args[1]).standardizedFileURL
        let folder = URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL.resolvingSymlinksInPath()
        var flags = args.dropFirst(4)
        var formats = [ProfileOutput]()
        var ocrName = false
        var fasm = false
        while let key = flags.popFirst() {
            switch key {
            case "--formats":
                guard let list = flags.popFirst() else { throw Failure(usage) }
                for value in list.split(separator:",",omittingEmptySubsequences:false) {
                    switch value {
                    case "png": formats.append(.png)
                    case "jpg","jpeg": formats.append(.jpeg)
                    case "tif","tiff": formats.append(.tiff)
                    case "pdf": formats.append(.pdf)
                    case "ocr": formats.append(.searchable)
                    default: throw Failure(usage)
                    }
                }
            case "--ocr-name": ocrName = true
            case "--fasm": fasm = true
            default: throw Failure(usage)
            }
        }
        if formats.isEmpty { formats = [profile.output] }
        guard Set(formats.map(\.suffix)).count == formats.count else { throw Failure("Повтор формата или два вида PDF.") }
        guard !args[1].isEmpty, !args[2].isEmpty, try folder.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true else {
            throw Failure("Выбери папку результатов.")
        }
        let backend = fasm ? Backend(binary:Bundle.main.resourceURL!.appendingPathComponent("server")) : nil
        defer { backend?.stop() }
        let command = Automation(profile:profile,formats:formats,folder:folder,ocrName:ocrName,backend:backend,job:job)
        if args[0] == "file" {
            guard types.contains(input.pathExtension.lowercased()), let stamp = FileStamp(input) else {
                throw Failure("Выбери файл PNG, TIFF, JPEG или HEIC.")
            }
            try command.export(input,version:stamp)
        } else {
            var a = stat(), b = stat()
            guard lstat(input.path,&a) == 0, a.st_mode & S_IFMT == S_IFDIR, stat(folder.path,&b) == 0,
                  a.st_dev != b.st_dev || a.st_ino != b.st_ino else { throw Failure("Нужны две разные папки.") }
            try command.watch(input,inputID:a,outputID:b)
        }
    }

    static func main(_ args: [String]) -> Int32 {
        if args == ["--help"] || args.isEmpty { print(usage); return 0 }
        return withSignals { job in try run(args,job:job,library:.read(.standard)) }
    }

    static func withSignals(_ run: (ScanRequest) throws -> Void) -> Int32 {
        let job = ScanRequest()
        let stops = [SIGINT,SIGTERM].map { number -> DispatchSourceSignal in
            signal(number,SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal:number,queue:.global())
            source.setEventHandler { job.cancel() }
            source.resume()
            return source
        }
        defer { stops.forEach { $0.cancel() } }
        do {
            try run(job)
            return 0
        } catch is CancellationError { return 130 }
        catch {
            do { try job.check() } catch { return 130 }
            fputs(((error as? Failure)?.message ?? "Ошибка чтения или записи.") + "\n",stderr)
            return 1
        }
    }
}
