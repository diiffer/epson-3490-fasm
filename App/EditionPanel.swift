import SwiftUI
import PDFKit

struct EditionPanel: View {
    let pages: [SheetPage]
    let initial: Int
    @Environment(\.dismiss) private var dismiss
    @State private var edition: PDFEdition?
    @State private var index = 0
    @State private var image: NSImage?
    @State private var tool = PDFTool.read
    @State private var query = ""
    @State private var text = ""
    @State private var first = "1"
    @State private var matches = [PDFSelection]()
    @State private var match = 0
    @State private var drawing = [CGPoint]()
    @State private var message = "Сборка копии…"
    @State private var busy = true
    @State private var cancel: ScanRequest?
    @State private var confirm = false
    @State private var discard = false
    @State private var dirty = false
    @State private var revision = 0
    @State private var scale = 1.0

    private var page: PDFPage? { edition?.document.page(at: index) }
    private var redacting: Bool { edition?.redacting == true }

    private func render() {
        guard let page else { return }
        let size = page.bounds(for: .mediaBox).size
        let ratio = 1400/max(1,size.width,size.height)
        image = page.thumbnail(of: CGSize(width: size.width*ratio, height: size.height*ratio), for: .mediaBox)
    }

    private func go(_ i: Int) {
        index = max(0,min(i,pages.count-1))
        drawing.removeAll()
        render()
    }

    private func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let item = Result { try PDFEdition(pages) }
            DispatchQueue.main.async {
                busy = false
                do {
                    edition = try item.get()
                    go(initial)
                    message = "Изменения попадут в отдельную копию"
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func edit(_ action: (PDFEdition) throws -> Void) {
        guard let edition, !busy else { return }
        do {
            try action(edition)
            revision += 1
            dirty = true
            message = redacting ? "Копия будет состоять из изображений" : "Изменения в копии"
            render()
        } catch { message = error.localizedDescription }
    }

    private func find(_ delta: Int = 0) {
        guard let edition, !query.isEmpty else { return }
        if delta == 0 {
            matches = edition.document.findString(query, withOptions: .caseInsensitive)
            match = 0
        } else if !matches.isEmpty { match = (match+delta+matches.count)%matches.count }
        guard matches.indices.contains(match), let page = matches[match].pages.first else {
            message = "Совпадений нет. Для сканов сначала выполни OCR."
            return
        }
        go(edition.document.index(for: page))
        message = "Совпадение \(match+1) из \(matches.count)"
    }

    private func save(estimate: Bool = false) {
        guard let edition else { return }
        let url: URL
        if estimate {
            url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = redacting ? "Redacted.pdf" : "Copy.pdf"
            guard panel.runModal() == .OK, let file = panel.url else { return }
            url = file
        }
        let job = ScanRequest()
        cancel = job
        busy = true
        message = estimate ? "Расчёт размера…" : "Сохранение…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> Int in
                try edition.export(url, check: job.check)
                defer { if estimate { try? FileManager.default.removeItem(at: url) } }
                return try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            }
            DispatchQueue.main.async {
                busy = false
                cancel = nil
                do {
                    let bytes = try result.get()
                    if !estimate { dirty = false }
                    message = (estimate ? "Около " : "Копия сохранена · ") +
                        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                } catch is CancellationError { message = "Отменено" }
                catch { message = error.localizedDescription }
            }
        }
    }

    private func printCopy() {
        guard let edition, !redacting,
              let operation = edition.document.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit,
                                                              autoRotate: true) else { return }
        operation.showsPrintPanel = true
        operation.run()
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Инструменты PDF", systemImage: "doc.richtext").foregroundStyle(accent).font(.headline)
                Spacer()
                Button { edit { $0.revert() } } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(edition?.canUndo != true || busy).keyboardShortcut("z").help("Отменить действие")
                Button { if dirty { discard = true } else { dismiss() } } label: {
                    Image(systemName: "xmark").padding(5)
                }.disabled(busy).keyboardShortcut(.cancelAction)
            }.buttonStyle(.plain)
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    board
                    Divider()
                    HStack {
                        Button { go(index-1) } label: { Image(systemName: "chevron.left") }.disabled(index == 0)
                        Text("\(index+1) / \(pages.count)").monospacedDigit()
                        Button { go(index+1) } label: { Image(systemName: "chevron.right") }.disabled(index+1 >= pages.count)
                        Spacer()
                        Button { scale = 1 } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                        Slider(value: $scale, in: 1...3).frame(width: 104)
                    }.buttonStyle(.plain)
                }.padding(12).graphitePanel()
                controls.padding(14).frame(width: 262).graphitePanel()
            }.frame(height: 432).disabled(busy || edition == nil)
            HStack {
                Text(message).font(.callout).lineLimit(2).foregroundStyle(Graphite.label)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                    if let cancel { Button("Отмена") { cancel.cancel() } }
                } else {
                    Button("Размер") { save(estimate: true) }.disabled(edition == nil)
                    Button { printCopy() } label: { Image(systemName: "printer") }
                        .keyboardShortcut("p").disabled(redacting || edition == nil).help("Печать")
                    Button(redacting ? "Удалить в копии…" : "Сохранить копию…") {
                        if redacting { confirm = true } else { save() }
                    }.buttonStyle(PanelButton(primary: true)).disabled(edition == nil).keyboardShortcut("s")
                }
            }.buttonStyle(PanelButton()).frame(height: 36)
        }.padding(16).frame(width: 840).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
            .onAppear(perform: load).interactiveDismissDisabled(busy || dirty)
            .alert("Удалить выделенные данные в новой копии?", isPresented: $confirm) {
                Button("Отмена", role: .cancel) {}
                Button("Создать копию", role: .destructive) { save() }
            } message: {
                Text("Все страницы станут изображениями. Поиск, закладки и редактируемые аннотации будут потеряны. Проверь каждую область. Оригиналы и черновик сохранятся.")
            }
            .alert("Закрыть без сохранения копии?", isPresented: $discard) {
                Button("Назад", role: .cancel) {}
                Button("Закрыть", role: .destructive) { dismiss() }
            }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(PDFTool.allCases, id: \.self) { item in
                Button {
                    drawing.removeAll()
                    tool = item
                } label: {
                    Label(item.rawValue, systemImage: item.icon).foregroundStyle(tool == item ? accent : Graphite.label)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        .background(tool == item ? Graphite.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain)
            }
            Divider()
            switch tool {
            case .read:
                HStack {
                    TextField("Поиск по тексту", text: $query).onSubmit { find() }
                        .onChange(of: query) { matches.removeAll() }
                    Button { find(-1) } label: { Image(systemName: "chevron.up") }.disabled(matches.isEmpty)
                    Button { find(matches.isEmpty ? 0 : 1) } label: { Image(systemName: "chevron.down") }
                }
            case .ink: Text("Распишись мышью или трекпадом. Это рисунок без цифрового сертификата.")
            case .note: Text("Введи текст ниже и нажми на страницу, чтобы оставить заметку.")
            case .redact: Text("Обведи область на листе. При экспорте все страницы станут изображениями без текстового слоя.")
            }
            if tool != .redact && tool != .ink {
                TextField("Текст или название", text: $text)
                HStack {
                    Button("Закладка") { edit { try $0.bookmark(index, title: text) } }
                    Button("Водяной знак") { edit { try $0.stamp(watermark: text) } }
                }.disabled(text.isEmpty)
                HStack {
                    TextField("С", text: $first).frame(width: 56)
                    Button("Пронумеровать") { edit { try $0.stamp(start: Int(first) ?? 0) } }
                }
                if let root = edition?.document.outlineRoot, root.numberOfChildren > 0 {
                    Menu("К закладке") {
                        ForEach(0..<root.numberOfChildren, id: \.self) { i in
                            if let child = root.child(at: i), let p = child.destination?.page {
                                Button(child.label ?? "Страница") { go(edition?.document.index(for: p) ?? 0) }
                            }
                        }
                    }.id(revision)
                }
            }
            Spacer()
            if redacting {
                Text("Областей удаления · \(edition?.marks.values.reduce(0) { $0 + $1.count } ?? 0)")
                    .foregroundStyle(accent)
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: false)
    }

    private var board: some View {
        GeometryReader { geo in
            if let image, let page {
                let b = page.bounds(for: .mediaBox)
                let factor = min(geo.size.width/b.width,geo.size.height/b.height)*scale
                let w = b.width*factor, h = b.height*factor
                ScrollView([.horizontal,.vertical]) {
                    Image(nsImage: image).resizable().frame(width: w,height: h)
                        .overlay {
                            Canvas { ctx,_ in
                                if tool == .read, matches.indices.contains(match), matches[match].pages.contains(page) {
                                    let hit = matches[match].bounds(for: page)
                                    let r = CGRect(x: hit.minX*factor,y: h-hit.maxY*factor,
                                                   width: hit.width*factor,height: hit.height*factor)
                                    ctx.fill(Path(r),with: .color(accent.opacity(0.45)))
                                }
                                for rect in edition?.marks[index] ?? [] {
                                    ctx.fill(Path(CGRect(x: rect.minX*factor,y: h-rect.maxY*factor,
                                                        width: rect.width*factor,height: rect.height*factor)),
                                             with: .color(.black))
                                }
                                if let first = drawing.first, let last = drawing.last {
                                    if tool == .redact {
                                        ctx.stroke(Path(area(first,last)),with: .color(.red),lineWidth: 2)
                                    } else if tool == .ink {
                                        var path = Path()
                                        path.addLines(drawing)
                                        ctx.stroke(path,with: .color(.blue),lineWidth: 2)
                                    }
                                }
                            }.allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            if tool != .read { drawing.append(drag.location) }
                        }.onEnded { drag in
                            let samples = drawing
                            drawing.removeAll()
                            let points = drag.startLocation
                            func convert(_ p: CGPoint) -> CGPoint {
                                CGPoint(x: min(b.width-0.01,max(0,p.x/factor)),
                                        y: min(b.height-0.01,max(0,(h-p.y)/factor)))
                            }
                            let a = convert(points), z = convert(drag.location)
                            switch tool {
                            case .read: break
                            case .note: edit { try $0.note(index, at: a, text: text) }
                            case .redact: edit { try $0.mask(index, rect: area(a,z)) }
                            case .ink: edit { try $0.signature(index, points: samples.map(convert)) }
                            }
                        })
                        .frame(minWidth: geo.size.width,minHeight: geo.size.height)
                }
            }
        }
    }

    private func area(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
    }
}
