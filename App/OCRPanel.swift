import SwiftUI
import UniformTypeIdentifiers

struct OCRButton: View {
    @ObservedObject var model: Workspace

    var body: some View {
        Button { model.showOCR = true } label: {
            Label("Текст", systemImage: "text.viewfinder").fixedSize().foregroundStyle(Graphite.cyan)
        }.keyboardShortcut("t", modifiers: [.command, .shift])
            .help("Распознать текст и сохранить PDF с поиском (⇧⌘T)")
    }
}

// Результаты живут только до закрытия панели. Файлы создаются по команде пользователя.
final class OCRSession: ObservableObject {
    @Published var pages = [OCRPage]()
    @Published var completed = 0
    @Published var status = ""
    @Published var error: String?
    @Published var stopping = false
    var hasText: Bool { pages.contains { !$0.text.isEmpty } }

    func reset() {
        pages = []
        completed = 0
        status = ""
        error = nil
    }

    private func run<T>(_ model: Workspace, title: String, work: @escaping (ScanRequest) throws -> T,
                        done: @escaping (T) -> Void) {
        guard model.task == nil, !model.batchActive else { return }
        let job = ScanRequest()
        model.request = job
        model.task = title
        error = nil
        status = ""
        model.queue.async {
            let result = Result { try work(job) }
            DispatchQueue.main.async {
                guard model.request === job else { return }
                model.request = nil
                model.task = nil
                self.stopping = false
                do { done(try result.get()) }
                catch {
                    if (try? job.check()) == nil { self.status = "Отменено" }
                    else { self.error = error.localizedDescription }
                }
            }
        }
    }

    func recognize(_ sources: [OCRSource], language: OCRLanguage, prepare: Bool, model: Workspace) {
        guard model.task == nil, !sources.isEmpty else { return }
        reset()
        let jobs = UInt8(model.jobs)
        let backend = prepare && !model.native ? model.backend : nil
        run(model, title: "Распознавание…") { job in
            try OCR.recognize(sources, language: language, backend: backend, jobs: jobs, job: job) { count in
                DispatchQueue.main.async { self.completed = count }
            }
        } done: { pages in
            self.pages = pages
            self.status = self.hasText ? "Готово · страниц \(pages.count)" : "Текст не найден"
        }
    }

    func export(to url: URL, pdf: Bool, model: Workspace) {
        let snapshot = pages
        guard hasText else { return }
        run(model, title: pdf ? "Запись PDF…" : "Запись TXT…") { job in
            if pdf { try SearchablePDF.export(snapshot, to: url, check: job.check) }
            else { try OCR.saveText(snapshot, to: url, check: job.check) }
        } done: { _ in
            model.lastFile = url
            self.status = "Сохранено · " + url.lastPathComponent
            if model.showPages { model.pdfNote = self.status }
            else { model.note = self.status }
        }
    }
}

struct OCRPanel: View {
    @ObservedObject var model: Workspace
    @StateObject private var session = OCRSession()
    @State private var language = OCRLanguage.both
    @State private var prepare = true
    @State private var alternate = false
    @State private var index = 0
    @Environment(\.dismiss) private var dismiss

    private var busy: Bool { model.task != nil }
    private var sources: [OCRSource] {
        if model.showPages { return (alternate ? model.selected : model.pages).map(OCRSource.page) }
        guard let frame = alternate ? model.output : model.source else { return [] }
        return [.image(frame)]
    }
    private var page: OCRPage? { session.pages.indices.contains(index) ? session.pages[index] : nil }
    private var count: Int { model.showPages ? (alternate ? model.selected.count : model.pages.count) : 1 }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "text.viewfinder").foregroundStyle(Graphite.cyan).font(.title2)
                Text("Распознавание текста").font(.headline)
                Spacer()
                Label("На этом Mac", systemImage: "lock").foregroundStyle(Graphite.label).font(.callout)
                Button { dismiss() } label: { Image(systemName: "xmark").padding(6) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).disabled(busy).help("Закрыть")
            }.padding(.horizontal, 6).frame(height: 32)
            HStack(spacing: 8) {
                VStack(spacing: 10) {
                    sourcePicker
                    preview
                    navigation
                }.padding(12).frame(width: 266).graphitePanel()
                VStack(spacing: 0) {
                    HStack {
                        Picker("Язык", selection: $language) {
                            ForEach(OCRLanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().fixedSize().accessibilityLabel("Язык распознавания")
                        Spacer()
                        Toggle("Подготовка FASM", isOn: $prepare).toggleStyle(.checkbox).disabled(model.native)
                            .help("Выровнять контраст и осветлить тёмный фон через Docker. Сними флажок для работы без Docker.")
                    }.disabled(busy).padding(.horizontal, 14).frame(height: 45)
                    Divider()
                    content.frame(maxWidth: .infinity, maxHeight: .infinity).background(Graphite.canvas)
                    Divider()
                    HStack(spacing: 10) {
                        if busy {
                            ProgressView().controlSize(.small)
                            Text(session.stopping ? "Отмена…" : model.task ?? "")
                            Spacer()
                            Button("Отменить") {
                                session.stopping = true
                                model.request?.cancel()
                            }.buttonStyle(PanelButton()).disabled(session.stopping)
                        } else {
                            Text(session.status).lineLimit(1).truncationMode(.middle).foregroundStyle(Graphite.label)
                            Spacer()
                            Button {
                                index = 0
                                session.recognize(sources, language: language, prepare: prepare, model: model)
                            } label: {
                                Label(page == nil ? "Распознать" : "Повторить", systemImage: "text.viewfinder")
                            }.buttonStyle(PanelButton(primary: true)).disabled(count == 0).keyboardShortcut(.defaultAction)
                        }
                    }.frame(height: 50).padding(.horizontal, 12)
                }.graphitePanel()
            }
            HStack(spacing: 8) {
                Button { copy() } label: {
                    Label("Копировать всё", systemImage: "doc.on.doc")
                }.help("Скопировать текст всех обработанных страниц")
                Spacer()
                Button("Сохранить TXT…") { save(pdf: false) }
                Button { save(pdf: true) } label: {
                    Label("PDF с поиском…", systemImage: "doc.text.magnifyingglass")
                }.buttonStyle(PanelButton(primary: true))
            }.buttonStyle(PanelButton()).disabled(!session.hasText || busy)
        }
        .padding(12).frame(width: 760, height: 510).background(Graphite.base)
        .preferredColorScheme(.dark).tint(accent).interactiveDismissDisabled(busy)
        .onAppear { prepare = !model.native; alternate = !model.showPages && model.output != nil && model.display != .original }
        .onChange(of: alternate) { _, _ in index = 0; session.reset() }
        .onChange(of: language) { _, _ in session.reset() }
        .onChange(of: prepare) { _, _ in session.reset() }
        .alert("Распознавание текста", isPresented: Binding(get: { session.error != nil },
            set: { if !$0 { session.error = nil } })) {
            Button("Закрыть") { session.error = nil }
        } message: { Text(session.error ?? "") }
    }

    @ViewBuilder private var sourcePicker: some View {
        if model.showPages || model.output != nil {
            Picker("Источник", selection: $alternate) {
                Text(model.showPages ? "Весь PDF · \(model.pages.count)" : "Снимок").tag(false)
                Text(model.showPages ? "Выбрано · \(model.selected.count)" : "Результат").tag(true)
            }.labelsHidden().pickerStyle(.segmented).disabled(busy)
        } else {
            Text(model.active?.title ?? "Снимок").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .frame(height: 22)
        }
    }

    private var preview: some View {
        GeometryReader { geo in
            if sources.indices.contains(index) {
                let image = thumbnail(sources[index])
                let scale = min(geo.size.width / CGFloat(image.width), geo.size.height / CGFloat(image.height))
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                    .overlay {
                        Canvas { context, size in
                            for line in page?.lines ?? [] {
                                let rect = CGRect(x: line.box.minX * size.width, y: (1 - line.box.maxY) * size.height,
                                                  width: line.box.width * size.width, height: line.box.height * size.height)
                                context.fill(Path(rect), with: .color(Graphite.cyan.opacity(0.25)))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(8).background(Graphite.base, in: RoundedRectangle(cornerRadius: 7))
    }

    private func thumbnail(_ source: OCRSource) -> CGImage {
        switch source {
        case .image(let frame): return frame.image
        case .page(let sheet): return sheet.thumbnail
        }
    }

    private var navigation: some View {
        HStack {
            Button { index -= 1 } label: { Image(systemName: "chevron.left") }.disabled(index == 0).help("Предыдущая")
            Spacer()
            Text(count > 0 ? "\(index + 1) / \(count)" : "Нет страниц").monospacedDigit()
            Spacer()
            Button { index += 1 } label: { Image(systemName: "chevron.right") }.disabled(index + 1 >= count).help("Следующая")
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).frame(height: 22).disabled(busy)
    }

    @ViewBuilder private var content: some View {
        if let page {
            if !page.text.isEmpty {
                ScrollView {
                    Text(page.text).font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.id(index)
            } else {
                Text("На странице нет распознанного текста").foregroundStyle(Graphite.label)
            }
        } else if busy {
            VStack(spacing: 12) {
                ProgressView(value: Double(session.completed), total: Double(max(1, count))).frame(width: 200)
                Text("Обработано страниц · \(session.completed) из \(count)").monospacedDigit()
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.viewfinder").font(.system(size: 32)).foregroundStyle(Graphite.cyan)
                Text("Текст появится здесь").font(.headline)
                Text(prepare ? "FASM настроит контраст на копии.\nДля этого нужен Docker." :
                        "Vision распознает текст без Docker.\nИзображение останется без изменений.")
                    .multilineTextAlignment(.center).foregroundStyle(Graphite.label)
            }
        }
    }

    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(OCR.text(session.pages), forType: .string) { session.status = "Текст скопирован" }
        else { session.error = "Не удалось скопировать текст" }
    }

    private func save(pdf: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = pdf ? [.pdf] : [.plainText]
        panel.directoryURL = model.folder
        let stem = model.showPages ? "Документ" : model.active?.url.deletingPathExtension().lastPathComponent ?? "Снимок"
        if pdf, !model.showPages, let profile = model.profile, profile.output == .searchable {
            panel.nameFieldStringValue = profile.filename(in: model.folder)
        } else { panel.nameFieldStringValue = stem + (pdf ? "-OCR.pdf" : ".txt") }
        if panel.runModal() == .OK, let url = panel.url {
            session.export(to: url, pdf: pdf, model: model)
        }
    }
}
