import SwiftUI

final class Lifecycle: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?
    weak var scanner: Scanner?
    var reopen: (() -> Void)?

    private var observing = false
    func start() {
        guard !observing else { return }
        observing = true
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleepMac), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wakeMac), name: NSWorkspace.didWakeNotification, object: nil)
        if workspace?.native != true { DispatchQueue.global(qos: .utility).async { Backend.recover() } }
        if workspace?.offline != true && workspace?.isPrivate != true {
            DispatchQueue.main.async { [weak self] in self?.workspace?.offerRecovery() }
        }
    }

    @objc func sleepMac(_ notification: Notification) {
        workspace?.suspend()
        scanner?.suspend()
    }

    @objc func wakeMac(_ notification: Notification) {
        scanner?.wake()
        if workspace?.native != true { DispatchQueue.global(qos: .utility).async { Backend.recover() } }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        scanner?.shutdown()
        workspace?.shutdown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let documents = workspace?.tabs.filter(\.dirty).count ?? 0
        let pdf = workspace?.pdfChanged == true
        let copy = workspace?.editionDirty == true
        let running = workspace?.batchActive == true
        guard pdf || copy || documents > 0 || running else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Есть несохранённые изменения"
        alert.informativeText = (documents > 0 ? "Вкладок с правками: \(documents). " : "")
            + (running ? "Очередь будет остановлена. " : "")
            + (copy ? "Правки в копии PDF будут потеряны. " : "")
            + (pdf ? "Черновик PDF будет удалён. " : "") + "Исходные снимки останутся."
        alert.addButton(withTitle: "Вернуться")
        alert.addButton(withTitle: "Выйти без сохранения")
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        DispatchQueue.main.async { self.reopen?() }
        return .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
enum Entry {
    @MainActor static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.first == "--cli" {
            exit(Automation.main(Array(arguments.dropFirst())))
        }
        Scanline.main()
    }
}

struct Scanline: App {
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle
    private static let offline = CommandLine.arguments.contains("--offline")
    private static let privateMode = CommandLine.arguments.contains("--private")
    @StateObject private var model = Workspace(offline: Scanline.offline, privateMode: Scanline.privateMode)
    @StateObject private var scanner = Scanner(discover: !Scanline.offline)

    var body: some Scene {
        Window(Scanline.privateMode ? "Scanline · Приватный режим" : "Scanline", id: "main") {
            Studio(model: model, scanner: scanner)
                .frame(minWidth: 980, minHeight: 670)
                .onAppear {
                    lifecycle.workspace = model
                    lifecycle.scanner = scanner
                    lifecycle.start()
                    lifecycle.reopen = { [openWindow] in openWindow(id: "main") }
                }
        }.defaultSize(width: 1190, height: 795)
        .windowResizability(.contentMinSize)
        .commands {
            ProjectCommands(model: model, scanner: scanner)
            StudioCommands(model: model, scanner: scanner)
            GuideCommands()
        }
        Window("О Scanline",id:"about") {
            AboutScanline(offline:Self.offline || Self.privateMode)
        }.windowResizability(.contentSize)
        Window("Справка Scanline",id:"guide") {
            Guide()
        }.defaultSize(width:570,height:560).windowResizability(.contentMinSize)
        Settings { Preferences(model: model, scanner: scanner) }
    }
}

struct Studio: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var pending: StudioAction?
    @State private var pressed: EpsonButton?
    var busy: Bool { scanner.active || scanner.switching || model.task != nil }
    var body: some View {
        Group {
            if model.showPages {
                PagesView(model: model)
            } else {
                scannerWorkspace
            }
        }
        .padding(6).background(Graphite.base)
        .background(TabKeys(model: model, scanner: scanner))
        .preferredColorScheme(.dark).tint(accent)
        .disabled(model.projectBusy)
        .sheet(isPresented: $model.showPalette, onDismiss: {
            if let pending, !busy { model.perform(pending) }
            pending = nil
        }) { Palette(model: model, pending: $pending) }
        .sheet(isPresented: $model.showOCR) { OCRPanel(model: model) }
        .sheet(item: $model.largePage) { page in LargePanel(model: model, page: page) }
        .sheet(isPresented: $model.showPhotos) {
            if let source = model.source { PhotoPanel(model: model, source: source) }
        }
        .onReceive(scanner.presses) { key in
            guard !busy, !model.cropping, !model.showPages, model.error == nil,
                  pressed == nil, NSApp.modalWindow == nil,
                  let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) ?? NSApp.mainWindow,
                  window.attachedSheet == nil else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            if key == .start && model.series && model.profiles.bound(to: key) == nil {
                model.capture(scanner, overviewOnly: false, button: key)
            } else { pressed = key }
        }
        .onChange(of: scanner.panelError) { _, error in
            if let error { model.error = error }
        }
        .alert(item: $pressed) { key in
            let profile = model.profiles.bound(to: key)
            let details = profile.map { "\($0.name) · \($0.paper.rawValue) · \($0.dpi) dpi" }
                ?? "\(model.paper.rawValue) · \(model.dpi) dpi"
            return Alert(title: Text("Epson · " + key.rawValue), message: Text(details),
                  primaryButton: .default(Text(profile == nil ? key.action : "Сканировать по профилю")) {
                      guard scanner.panel == .ready, !busy else { return }
                      if let profile {
                          guard model.useProfile(profile, supported: scanner.dpi) else { return }
                          model.capture(scanner, overviewOnly: false, button: .start)
                      } else { model.capture(scanner, overviewOnly: false, button: key) }
                  }, secondaryButton: .cancel(Text("Отмена")))
        }
        .alert("Scanline", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("Закрыть") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onChange(of: scanner.dpi) { _, list in
            if !list.contains(model.dpi), let first = list.first { model.dpi = first }
        }
    }

    private var scannerWorkspace: some View {
        GeometryReader { geo in
            let width = model.layout.width(geo.size.width)
            let height = model.layout.height(geo.size.height)
            HStack(spacing: 0) {
                VStack(spacing: 6) {
                    WorkspaceTabs(model: model).disabled(busy || model.cropping)
                    sidebar.disabled(model.cropping)
                }.frame(width: width)
                PanelGrip(vertical: true, size: width, maximum: min(414,geo.size.width-670), value: $model.layout.sidebar)
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        toolbar.disabled(model.cropping)
                        if model.source != nil && !model.showingBed {
                            Divider()
                            EditingBar(model: model).disabled(busy)
                        }
                        PreviewCanvas(model: model, scanner: scanner).disabled(busy)
                    }.graphitePanel()
                    if model.showBatch {
                        PanelGrip(vertical: false, size: height, maximum: min(410,geo.size.height-390),
                                      value: $model.layout.queue)
                        BatchPanel(model: model, scanner: scanner).frame(height: height)
                    }
                    footer.graphitePanel().padding(.top,6)
                }
            }
        }
    }

    private func section(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
    }

    var sidebar: some View {
        VStack(spacing: 6) {
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "scanner").foregroundStyle(Graphite.cyan)
                    Text("Epson Perfection 3490 Photo").fontWeight(.medium)
                    Spacer()
                }.padding(.horizontal, 16).frame(height: 42)
                Divider()
                GeometryReader { geo in
                    ScrollView {
                        settings(compact: geo.size.height < 550).padding(.horizontal, 16).padding(.bottom, 5)
                    }
                }
                primaryAction.padding(.horizontal, 16).padding(.vertical, 9)
            }.graphitePanel()
            documentBox.padding(10).graphitePanel()
        }
    }

    private func settings(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                section("СКАНЕР")
                Spacer()
                Circle().fill(scanner.connected ? Color.green : Color.secondary).frame(width: 7, height: 7)
                Text(scanner.connected ? "Подключён" : "Нет связи").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, compact ? 6 : 16)
            ProfileMenu(model: model, scanner: scanner)
                .disabled(busy || model.batchActive)
                .padding(.bottom, compact ? 6 : 10)
            Toggle("Кнопки Epson", isOn: Binding(
                get: { scanner.panel == .ready || scanner.panel == .opening },
                set: { scanner.listen($0) }
            )).toggleStyle(.switch).controlSize(.small)
                .disabled(!scanner.connected || busy).padding(.bottom, compact ? 5 : 10)
                .help("Включи для управления с корпуса. На время работы сканер занят Scanline.")
            VStack(spacing: compact ? 5 : 10) {
                HStack {
                    Text("Область")
                    Spacer()
                    Picker("Область", selection: $model.paper) {
                        ForEach(Paper.allCases, id: \.self) { paper in
                            Text(paper.rawValue).tag(paper).disabled(paper == .custom && model.overview == nil)
                        }
                    }.labelsHidden().frame(width: 142, alignment: .trailing)
                }
                HStack {
                    Text("Разрешение")
                    Spacer()
                    Picker("Разрешение", selection: $model.dpi) {
                        ForEach(scanner.dpi, id: \.self) { Text("\($0) dpi").tag($0) }
                    }.labelsHidden().frame(width: 142, alignment: .trailing)
                }
                let area = model.paper.rect(bed: scanner.bed, selection: model.selection)
                let w = Int((area.width * CGFloat(model.dpi)).rounded())
                let h = Int((area.height * CGFloat(model.dpi)).rounded())
                let large = w*h*3 > limit
                HStack {
                    Text(verbatim: "\(w) × \(h) px")
                    Spacer()
                    Text("\(Double(w*h*3)/1048576, specifier: "%.1f") МиБ")
                }.font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(large ? Color.orange : Color.secondary)
                if large {
                    Text(w*h*3 > Frame.captureLimit ? "Уменьши dpi или область захвата." :
                         model.series ? "Выключи серию для большого TIFF." : "Один TIFF по полосам, без профиля.")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Button { model.capture(scanner, overviewOnly: true) } label: {
                    Label("Обзор планшета", systemImage: "viewfinder").frame(maxWidth: .infinity)
                }.buttonStyle(PanelButton())
                Button { model.capture(scanner, overviewOnly: false) } label: {
                    Label(model.series ? "Сканировать в серию" : "Сканировать", systemImage: "scanner").frame(maxWidth: .infinity)
                }.buttonStyle(PanelButton(primary: true)).keyboardShortcut("r")
                    .disabled(w*h*3 > Frame.captureLimit || (large && (model.series || model.batchActive)))
                    .contextMenu {
                        Button("Сканировать TIFF RGB16 по полосам") {
                            model.capture(scanner, overviewOnly: false, bits: 16)
                        }.disabled(model.series || model.batchActive || w*h*6 > Frame.captureLimit)
                    }
            }.disabled(!scanner.connected || busy)
            Divider().padding(.vertical, compact ? 6 : 16)
            HStack {
                section("ОБРАБОТКА")
                Spacer()
                Menu {
                    Picker("Обработка", selection: $model.native) {
                        Text("FASM · Docker").tag(false)
                        Text("На Mac без Docker").tag(true)
                    }
                } label: {
                    Text(model.engineName).font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.secondary.opacity(0.1), in: Capsule())
                }.menuStyle(.borderlessButton).fixedSize()
                    .disabled(busy || model.offline || model.batchActive || model.showOCR || model.showPhotos)
                    .help("Выбрать способ обработки")
            }.padding(.bottom, compact ? 5 : 10)
            FilterPanel(model: model, compact: compact).disabled(busy)
            if model.usesThreshold {
                HStack {
                    Text("Порог")
                    Slider(value: $model.threshold, in: 0...255, step: 1)
                    Text("\(Int(model.threshold))").monospacedDigit().frame(width: 30)
                }.padding(.top, compact ? 5 : 12).disabled(busy)
            }
            HStack {
                if model.native {
                    Label("Локальная обработка", systemImage: "desktopcomputer").foregroundStyle(Graphite.label)
                } else {
                    Text("Процессы")
                    Spacer()
                    Stepper("\(model.jobs)", value: $model.jobs, in: 1...8)
                        .monospacedDigit().fixedSize()
                }
            }.padding(.top, compact ? 5 : 15).disabled(busy)
        }
    }

    @ViewBuilder private var primaryAction: some View {
        if busy {
            Button(role: .cancel) {
                if scanner.active { scanner.cancel() }
                else if model.batchActive { model.cancelBatch() }
                else { model.request?.cancel() }
            } label: {
                Label("Отменить", systemImage: "xmark.circle").frame(maxWidth: .infinity)
            }.disabled(!scanner.active && model.request == nil && !model.batchActive).keyboardShortcut(.cancelAction).controlSize(.large)
        } else {
            Button(action: model.process) {
                Label(model.chainMode ? "Применить цепочку" : "Обработать", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }.buttonStyle(PanelButton(primary: true))
            .disabled(model.source == nil || model.showingBed).keyboardShortcut(.return)
        }
    }

    private var documentBox: some View {
        HStack {
            Button { model.showPhotos = true } label: {
                Label("Фото", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            }.buttonStyle(PanelButton()).disabled(model.source == nil || model.showingBed)
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .help("Разделить фотографии с общего снимка (⇧⌘P)")
            Button(action: model.addPage) {
                Label(model.pages.isEmpty ? "В PDF" : "В PDF · \(model.pages.count)", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
            }.buttonStyle(PanelButton()).disabled(model.source == nil || model.showingBed).keyboardShortcut("d")
        }.disabled(busy)
    }

    var toolbar: some View {
        HStack(spacing: 12) {
            TabStrip(model: model)
            Button { model.showPalette = true } label: { Image(systemName: "command") }
                .disabled(!model.canRun(.palette)).help("Палитра команд").accessibilityLabel("Палитра команд")
            LargeButton(model: model)
            Button(action: model.open) { Image(systemName: "folder") }.accessibilityLabel("Открыть файл").help("Открыть файл (⌘O)")
                .keyboardShortcut("o")
            if model.overview != nil && model.source != nil {
                Button(model.showingBed ? "К снимку" : "К обзору") {
                    model.showingBed.toggle()
                }
            }
            if !model.showingBed && model.output != nil {
                Picker("Просмотр", selection: $model.display) {
                    ForEach(Display.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 120)
            }
            SettingsLink { Image(systemName: "gearshape") }.help("Настройки (⌘,)")
            Button(action: model.save) { Label(model.exportFormat == .searchable ? "PDF с поиском" : "Экспорт " + model.exportFormat.rawValue, systemImage: "square.and.arrow.down") }
                .keyboardShortcut("s").disabled(model.source == nil || model.showingBed)
                .help(model.display == .original ? "Сохранить снимок с правками" : "Сохранить результат обработки")
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).disabled(busy)
            .lineLimit(1).padding(.leading, 7).padding(.trailing, 16).frame(height: 42)
    }

    var footer: some View {
        HStack(spacing: 10) {
            Button { model.showBatch.toggle() } label: {
                Label("Очередь", systemImage: "list.bullet.rectangle")
                    .foregroundStyle(model.showBatch || model.series ? accent : Graphite.label)
            }.keyboardShortcut("j").help("Показать или скрыть очередь (⌘J)")
            Divider().frame(height: 15)
            if busy {
                if scanner.active && scanner.progress > 0 {
                    ProgressView(value: scanner.progress).frame(width: 95)
                    Text("\(Int(scanner.progress*100))%").monospacedDigit()
                } else { ProgressView().controlSize(.small) }
                Text(scanner.active ? scanner.message : (model.task ?? "Кнопки Epson…"))
            } else {
                if let url = model.lastFile {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                        Image(systemName: "folder")
                    }.buttonStyle(.plain).help("Показать в Finder")
                }
                if model.resultOutdated {
                    Label("Показан прошлый результат", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(accent).lineLimit(1)
                        .help("При экспорте сохранится показанный результат. Нажми Enter, чтобы применить новые настройки.")
                } else {
                    Text(model.showingBed ? "Выдели область на планшете" : model.note).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if let frame = model.visible {
                Text(verbatim: "\(frame.w) × \(frame.h) px  ·  \(Int(frame.dpi)) dpi").monospacedDigit()
                Divider().frame(height: 15)
                Button { model.zoom = max(1, model.zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(model.zoom == 1).keyboardShortcut("-")
                Button(model.zoom == 1 ? "Вписать" : "×\(Double(model.zoom).formatted(.number.precision(.fractionLength(1))))") { model.zoom = 1 }
                    .frame(width: 54).keyboardShortcut("0")
                Button { model.zoom = min(6, model.zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
                    .disabled(model.zoom == 6).keyboardShortcut("=")
            }
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).font(.system(size: 12))
        .padding(.horizontal, 14).frame(height: 33)
    }
}
