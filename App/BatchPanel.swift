import SwiftUI

struct BatchPanel: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var section = 0
    @State private var choosing = false
    @State private var selected = Set<UUID>()
    @State private var confirmSeries = false

    private var locked: Bool { model.cropping || scanner.active || scanner.switching || model.task != nil }
    private var rows: [BatchItem] {
        switch section {
        case 1: return model.batch.filter { $0.status == .done }
        case 2: return model.batch.filter { $0.status == .failed }
        default: return model.batch
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.batch.isEmpty {
                VStack(spacing: 10) {
                    Text("Добавь снимки в очередь или включи серию для сканера").foregroundStyle(Graphite.label)
                    HStack {
                        Button("Вкладки…") { chooseTabs() }.disabled(model.tabs.isEmpty)
                        Button("Файлы…") { model.chooseBatch(folderOnly: false) }
                        Button("Папка…") { model.chooseBatch(folderOnly: true) }
                    }.buttonStyle(PanelButton()).disabled(locked)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                Text(section == 2 ? "Ошибок нет" : "Готовых страниц пока нет")
                    .foregroundStyle(Graphite.label).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(rows) { item in
                                BatchRow(model: model, item: item, locked: locked).id(item.id)
                            }
                        }.padding(5)
                    }.onChange(of: model.batch.first { $0.status == .running }?.id, initial: true) { _, id in
                        if section == 0, let id { reader.scrollTo(id) }
                    }
                }
            }
            Divider()
            status
        }.background(Graphite.canvas).graphitePanel()
        .onChange(of: model.batch.count) { _, _ in section = 0 }
        .sheet(isPresented: $choosing) { tabPicker }
        .alert("Включить серию?", isPresented: $confirmSeries) {
            Button("Отмена", role: .cancel) {}
            Button("Включить") { model.series = true }
        } message: {
            Text("Новые сканы попадут в очередь. При включённых кнопках Epson нажатие Start во вкладке «Сканер» запустит сканирование без дополнительного подтверждения.")
        }
    }

    private func tab(_ title: String, _ index: Int, _ count: Int) -> some View {
        let active = section == index
        return Button { section = index } label: {
            HStack(spacing: 5) {
                Text(title)
                if count > 0 { Text("\(count)").font(.caption.monospacedDigit()) }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .foregroundStyle(active ? accent : Graphite.label)
            .background(active ? Graphite.selected : .clear, in: UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7))
            .overlay(alignment: .bottom) { Rectangle().fill(active ? accent : .clear).frame(height: 1) }
        }
    }

    private var header: some View {
        HStack(spacing: 3) {
            tab("Очередь", 0, model.batch.count)
            tab("Готово", 1, model.batch.filter { $0.status == .done }.count)
            tab("Ошибки", 2, model.batch.filter { $0.status == .failed }.count)
            Spacer()
            HStack(spacing: 13) {
                Menu {
                    Button("Текущая вкладка") {
                        if let tab = model.active { model.enqueue(tabs: [tab]) }
                    }.disabled(model.active == nil)
                    Button("Выбрать вкладки…") { chooseTabs() }.disabled(model.tabs.isEmpty)
                    Button("Все вкладки") { model.enqueue(tabs: model.tabs) }.disabled(model.tabs.isEmpty)
                    Divider()
                    Button("Файлы…") { model.chooseBatch(folderOnly: false) }
                    Button("Папка…") { model.chooseBatch(folderOnly: true) }
                } label: { Image(systemName: "plus") }
                .disabled(model.batchStopping || (locked && !model.batchActive)).help("Добавить в очередь")
                if model.batchActive {
                    Button { model.pauseBatch() } label: {
                        Image(systemName: model.batchPaused ? "play.fill" : "pause.fill")
                    }.disabled(model.batchStopping).help(model.batchPaused ? "Продолжить" : "Пауза после текущего листа")
                    Button { model.cancelBatch() } label: { Image(systemName: "stop.fill") }.disabled(model.batchStopping).help("Остановить очередь")
                } else {
                    Button { model.retryBatch() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(locked || !model.batch.contains { $0.status == .failed }).help("Повторить ошибки")
                    Button { model.clearBatch() } label: { Image(systemName: "trash") }
                        .disabled(locked || model.batch.isEmpty).help("Очистить список, сохранив результаты")
                }
                options.disabled(locked)
                Button { model.showBatch = false } label: { Image(systemName: "xmark") }.help("Скрыть очередь (⌘J)")
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 10)
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).padding(.horizontal, 6)
            .padding(.top, 4).background(Graphite.panel)
    }

    private var options: some View {
        Menu {
            Toggle("Определить границы", isOn: $model.batchOptions.bounds)
            Toggle("Выровнять", isOn: $model.batchOptions.deskew)
            Toggle("Пропускать пустые листы", isOn: $model.batchOptions.skipBlank)
            Divider()
            Picker("Результат", selection: $model.batchOptions.png) {
                Text("Добавить в PDF").tag(false)
                Text("Пронумерованные PNG").tag(true)
            }.pickerStyle(.inline)
        } label: { Image(systemName: "slider.horizontal.3") }.help("Параметры новых заданий")
    }

    private var status: some View {
        HStack(spacing: 10) {
            Button {
                if model.series { model.series = false } else { confirmSeries = true }
            } label: {
                Label(model.series ? "Серия включена" : "Серия", systemImage: model.series ? "checkmark.circle.fill" : "scanner")
                    .foregroundStyle(model.series ? accent : Graphite.label)
            }.disabled(locked).help("Автоматически обрабатывать новые сканы")
            Divider().frame(height: 13)
            Text(model.batchOptions.png ? "PNG" : "В PDF")
            if model.batchOptions.skipBlank { Image(systemName: "rectangle.dashed").help("Пропуск пустых листов") }
            Spacer()
            if model.batchActive {
                if model.batchStopping { Text("Остановка…") }
                else if model.batchPaused { Text(model.request == nil ? "Пауза" : "Пауза после листа") }
                else if let seconds = model.batchETA { Text("≈ \(seconds) с") }
                ProgressView(value: Double(model.batch.count - model.batchPending), total: Double(model.batch.count))
                    .frame(width: 92)
                Text("\(model.batch.count - model.batchPending) / \(model.batch.count)").monospacedDigit()
            } else if !model.pages.isEmpty {
                Button("Открыть PDF →") { model.showPages = true }.disabled(locked).foregroundStyle(Graphite.cyan)
            }
        }.font(.callout).buttonStyle(.plain).foregroundStyle(Graphite.label)
            .frame(height: 28).padding(.horizontal, 12).background(Graphite.panel)
    }

    private func chooseTabs() {
        selected = Set(model.tabs.map(\.id))
        choosing = true
    }

    private var tabPicker: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Вкладки для обработки").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(model.tabs) { tab in
                        Toggle(tab.title, isOn: Binding(get: { selected.contains(tab.id) }, set: {
                            if $0 { selected.insert(tab.id) } else { selected.remove(tab.id) }
                        })).lineLimit(1).truncationMode(.middle).help(tab.url.path)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 260)
            HStack {
                Button("Отмена") { choosing = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Обработать · \(selected.count)") {
                    choosing = false
                    model.enqueue(tabs: model.tabs.filter { selected.contains($0.id) })
                }.buttonStyle(PanelButton(primary: true)).disabled(selected.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 420).background(Graphite.panel)
    }
}

private struct BatchRow: View {
    @ObservedObject var model: Workspace
    let item: BatchItem
    let locked: Bool

    private var icon: String {
        switch item.status {
        case .done: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .blank: return "doc"
        case .cancelled: return "xmark.circle"
        default: return "circle"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            if item.status == .running { ProgressView().controlSize(.small).frame(width: 17) }
            else {
                Image(systemName: icon).frame(width: 17)
                    .foregroundStyle(item.status == .failed ? Color.orange : item.status == .done ? Graphite.cyan : Graphite.label)
            }
            Text(String(format: "%03d", item.number)).monospacedDigit().foregroundStyle(Graphite.label)
            Text(item.url.lastPathComponent).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if item.detail.isEmpty {
                Text(item.recipe).font(.caption).foregroundStyle(Graphite.label)
            } else {
                Text(item.detail).font(.caption).foregroundStyle(.orange).frame(maxWidth: 200)
            }
            Text(item.photo?.format.rawValue ?? (item.destination == nil ? "PDF" : "PNG"))
                .font(.caption.monospaced()).foregroundStyle(Graphite.label)
            Text(item.status.rawValue).frame(width: 92, alignment: .trailing)
            Group {
                if item.canRetry {
                    Button { model.retryBatch(item.id) } label: { Image(systemName: "arrow.clockwise") }
                        .help(item.status == .blank ? "Включить этот лист" : "Повторить").disabled(locked)
                } else if item.status == .done, let url = item.destination, FileManager.default.fileExists(atPath: url.path) {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }
                        .help("Показать в Finder")
                } else { Color.clear }
            }.frame(width: 17, height: 18)
        }.buttonStyle(.plain).lineLimit(1).padding(.horizontal, 9).frame(height: 28)
        .foregroundStyle(item.status == .running ? accent : Color.primary)
        .background(item.status == .running ? Graphite.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
        .help(item.detail.isEmpty ? item.url.lastPathComponent : item.detail)
    }
}
