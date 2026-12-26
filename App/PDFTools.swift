import Foundation

enum PDFSplit: String, CaseIterable {
    case interval = "Через каждые N страниц"
    case ranges = "По диапазонам"
    case bookmarks = "По закладкам"
    case size = "По размеру в МБ"
}

enum PDFTools {
    static func interleave(_ front: [SheetPage], _ back: [SheetPage], reverse: Bool) -> [SheetPage] {
        let second = reverse ? Array(back.reversed()) : back
        var pages = [SheetPage]()
        for i in 0..<max(front.count, second.count) {
            if front.indices.contains(i) { pages.append(front[i]) }
            if second.indices.contains(i) { pages.append(second[i]) }
        }
        return pages
    }

    static func split(_ pages: [SheetPage], mode: PDFSplit, value: String) throws -> [[SheetPage]] {
        guard !pages.isEmpty else { throw Failure("Добавь страницы") }
        let n = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        switch mode {
        case .interval:
            guard n > 0 else { throw Failure("Укажи число страниц больше нуля") }
            let step = min(pages.count, n)
            return stride(from: 0, to: pages.count, by: step).map { Array(pages[$0..<min($0 + step, pages.count)]) }
        case .ranges:
            return try value.components(separatedBy: ",").map { part in
                let bounds = part.replacingOccurrences(of: "–", with: "-").components(separatedBy: "-")
                guard bounds.count <= 2, let first = Int(bounds[0].trimmingCharacters(in: .whitespaces)),
                      let last = Int(bounds.last!.trimmingCharacters(in: .whitespaces)),
                      first > 0, last >= first, last <= pages.count else {
                    throw Failure("Проверь диапазоны. Например, 1-3, 4, 5-7. Всего страниц — \(pages.count).")
                }
                return Array(pages[(first-1)..<last])
            }
        case .bookmarks:
            let cuts = [0] + pages.indices.filter { $0 > 0 && pages[$0].record.bookmark } + [pages.count]
            guard cuts.count > 2 else { throw Failure("В документе нет закладок первого уровня после первой страницы") }
            return zip(cuts, cuts.dropFirst()).map { Array(pages[$0..<$1]) }
        case .size:
            guard (1...10000).contains(n) else { throw Failure("Укажи целое число от 1 до 10 000 МБ") }
            var parts = [[SheetPage]](), group = [SheetPage]()
            var bytes = 0
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: temp) }
            let sample = temp.appendingPathComponent("page.pdf")
            for page in pages {
                try PDFDraft.export([page], to: sample)
                let count = try sample.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                try FileManager.default.removeItem(at: sample)
                if !group.isEmpty && bytes + count > n * 1_000_000 {
                    parts.append(group)
                    group = []
                    bytes = 0
                }
                group.append(page)
                bytes += count
            }
            return parts + [group]
        }
    }

    // Пользователь увидит готовую папку только после успешной записи всех файлов.
    static func batch(_ groups: [[SheetPage]], at url: URL, format: String = "pdf") throws {
        let fm = FileManager.default
        guard !groups.isEmpty, !fm.fileExists(atPath: url.path) else { throw Failure("Выбери новое имя папки") }
        let temp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        for (i, pages) in groups.enumerated() {
            try autoreleasepool {
                let file = temp.appendingPathComponent(String(format: "%03d", i+1)).appendingPathExtension(format)
                if format == "pdf" { try PDFDraft.export(pages, to: file); return }
                guard let page = pages.first, pages.count == 1, ["png", "jpg"].contains(format) else {
                    throw Failure("Проверь формат страницы")
                }
                let frame = try page.render(maxSide: min(6000, max(page.size.width, page.size.height) * 300 / 72))
                if format == "png" { try frame.save(file) }
                else { try frame.jpeg().write(to: file, options: .withoutOverwriting) }
            }
        }
        try fm.moveItem(at: temp, to: url)
    }
}
