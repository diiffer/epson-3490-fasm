import Foundation
import UniformTypeIdentifiers

enum ProfileOutput: String, CaseIterable, Codable {
    case pdf = "PDF"
    case searchable = "PDF с поиском"
    case tiff = "TIFF"
    case jpeg = "JPEG"
    case png = "PNG"

    var image: PhotoFormat? { PhotoFormat(rawValue: rawValue) }
    var type: UTType { image?.type ?? .pdf }
    var suffix: String { image?.fileExtension ?? "pdf" }
}

struct ScanProfile: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var dpi = 300
    var paper = Paper.a4
    var filter = Filter.automatic
    var chain = [FilterStep]()
    var threshold = 128
    var jobs = 4
    var output = ProfileOutput.pdf
    var pattern = "{profile}-{date}-{n}"

    static let builtins = [
        ScanProfile(id: "document", name: "Документ"),
        ScanProfile(id: "notes", name: "Конспект", filter: .gray, chain: [.median, .clean]),
        ScanProfile(id: "photo", name: "Фотография", dpi: 600, paper: .photo, filter: .restore, output: .tiff),
        ScanProfile(id: "text", name: "Чёрно-белый текст", filter: .otsu),
        ScanProfile(id: "archive", name: "Архив", dpi: 600, filter: .color, output: .tiff),
        ScanProfile(id: "ocr", name: "Распознавание", filter: .color, output: .searchable),
        ScanProfile(id: "quick", name: "Быстрый скан", dpi: 150, filter: .color, output: .jpeg)
    ]

    var recipe: String {
        chain.isEmpty ? filter.rawValue : chain.map(\.shortName).joined(separator: " → ")
    }

    private func validPart(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".") &&
        value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
        value.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:{}"))) == nil
    }

    private func template(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return pattern.replacingOccurrences(of: "{date}", with: formatter.string(from: date))
            .replacingOccurrences(of: "{profile}", with: name)
    }

    func stem(number: Int, date: Date) -> String {
        template(date).replacingOccurrences(of: "{n}", with: String(format: "%04d", number))
    }

    func validate() throws {
        guard validPart(name), name.count <= 36 else { throw Failure("Введи название до 36 символов без / : { }.") }
        let example = stem(number: 1, date: Date())
        guard pattern.count <= 80, validPart(example), example.utf8.count <= 220 else {
            throw Failure("Проверь шаблон имени. Допустимы {profile}, {date} и {n}.")
        }
        guard Scanner.resolutions.contains(dpi), paper != .custom, (1...8).contains(jobs),
              (0...255).contains(threshold), chain.count <= FilterStep.maxCount,
              Set(chain).count == chain.count else { throw Failure("Проверь область, разрешение и фильтры.") }
        let area = paper.rect(bed: CGSize(width: 8.5, height: 11.7), selection: .zero)
        try Frame.validate(Int(ceil(area.width * CGFloat(dpi))), Int(ceil(area.height * CGFloat(dpi))))
    }

    func filename(in folder: URL, date: Date = Date()) -> String {
        let base = template(date)
        let numbered = base.contains("{n}")
        func file(_ n: Int) -> String {
            let suffix = numbered || n == 1 ? "" : "-\(n)"
            let name = base.replacingOccurrences(of: "{n}", with: String(format: "%04d", n))
            return name + suffix + "." + output.suffix
        }
        let first = file(1)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(first).path) else { return first }
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [first])
        var n = 2
        while existing.contains(file(n)) { n += 1 }
        return file(n)
    }
}

struct ProfileLibrary: Codable {
    static let key = "scanProfiles.v1"
    private(set) var custom = [ScanProfile]()
    private(set) var buttons = [String: String]()
    var selected: String?
    var all: [ScanProfile] { ScanProfile.builtins + custom }
    var current: ScanProfile? { all.first { $0.id == selected } }

    func bound(to button: EpsonButton) -> ScanProfile? {
        all.first { $0.id == buttons[button.rawValue] }
    }

    mutating func bind(_ button: EpsonButton, to id: String?) {
        buttons[button.rawValue] = all.first { $0.id == id }?.id
    }

    mutating func store(_ profile: ScanProfile) throws {
        try profile.validate()
        guard UUID(uuidString: profile.id) != nil else { throw Failure("Создай копию встроенного профиля.") }
        guard !all.contains(where: {
            $0.id != profile.id && $0.name.localizedCaseInsensitiveCompare(profile.name) == .orderedSame
        }) else { throw Failure("Такое название уже есть.") }
        if let i = custom.firstIndex(where: { $0.id == profile.id }) { custom[i] = profile }
        else { custom.append(profile) }
    }

    mutating func remove(_ id: String) {
        guard custom.contains(where: { $0.id == id }) else { return }
        custom.removeAll { $0.id == id }
        buttons = buttons.filter { $0.value != id }
        if selected == id { selected = nil }
    }

    static func read(_ defaults: UserDefaults) -> Self {
        var result = Self()
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return result }
        for item in saved.custom { try? result.store(item) }
        result.selected = result.all.first { $0.id == saved.selected }?.id
        for button in EpsonButton.allCases { result.bind(button, to: saved.buttons[button.rawValue]) }
        return result
    }
}

extension Workspace {
    var profile: ScanProfile? { profiles.current }
    var exportFormat: ProfileOutput { profile?.output ?? .png }
    var colorFilter: Filter? { !chainMode && (filter == .color || filter == .restore || filter == .smart) ? filter : nil }

    var settingsProfile: ScanProfile {
        var item = profile ?? ScanProfile(name: "", output: .png)
        item.dpi = dpi
        item.paper = paper
        item.jobs = jobs
        item.chain = chainMode ? chain : []
        if !chainMode { item.filter = filter }
        if usesThreshold { item.threshold = Int(threshold) }
        return item
    }

    @discardableResult
    func useProfile(_ item: ScanProfile, supported: [Int]) -> Bool {
        guard task == nil, !batchActive, !cropping else { return false }
        do { try item.validate() } catch { report(error); return false }
        guard supported.contains(item.dpi) else {
            error = "Сканер не поддерживает \(item.dpi) dpi. Создай копию с другим разрешением."
            return false
        }
        profiles.selected = item.id
        dpi = item.dpi
        paper = item.paper
        jobs = item.jobs
        filter = item.filter
        chainMode = !item.chain.isEmpty
        if chainMode { setChain(item.chain) }
        threshold = Double(item.threshold)
        if colorFilter == .color { display = .original }
        note = "\(item.name) · \(item.recipe) · \(item.output.rawValue)"
        return true
    }
}

extension ImageProcessor {
    func render(_ source: Frame, color: Filter?, steps: [FilterStep], threshold: UInt8?, batch: Bool = false) throws -> Frame {
        if color == .color { return source }
        if color == .smart { return try tidy(source, batch: batch) }
        if color == .restore {
            let preview = try Edits().apply(to: source, maxSide: 800)
            let rgb = try PhotoRGB(preview, backend: backend, job: job, jobs: jobs)
            try job.check()
            return try rgb.restore(source, amount: 0.5)
        }
        return try apply(source, steps: steps, threshold: threshold, batch: batch)
    }
}
