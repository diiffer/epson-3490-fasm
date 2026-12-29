import SwiftUI
import UniformTypeIdentifiers

struct LargeButton: View {
    @ObservedObject var model: Workspace

    var body: some View {
        Button {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.tiff]
            if panel.runModal() == .OK, let url = panel.url { model.openLarge(url) }
        } label: { Image(systemName: "rectangle.split.1x2") }
            .help("Открыть TIFF по полосам (⇧⌘L)")
            .accessibilityLabel("Открыть TIFF по полосам")
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(model.batchActive)
    }
}

struct LargePanel: View {
    @ObservedObject var model: Workspace
    let page: LargePage
    @State private var mode = StripMode.gray
    @State private var big = false
    private var source: TIFFSource { page.source }
    private var spec: TIFFOutput { source.output(mode, big: big) }
    private var required: Bool { source.output(mode, big: false).big }

    private func export() {
        let save = NSSavePanel()
        save.allowedContentTypes = [.tiff]
        save.nameFieldStringValue = page.name + "-export.tiff"
        guard save.runModal() == .OK, let url = save.url else { return }
        model.exportLarge(page, to: url, mode: mode, big: spec.big)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("TIFF по полосам", systemImage: "rectangle.split.1x2").font(.headline).foregroundStyle(accent)
                Spacer()
                Text(page.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Graphite.label)
            }
            HStack(spacing: 8) {
                Image(decorative: page.preview.image, scale: 1).resizable().scaledToFit()
                    .frame(width: 290, height: 268).padding(10).graphitePanel()
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(source.w) × \(source.h) px").font(.headline.monospacedDigit())
                    Text("\(source.big ? "BigTIFF" : "TIFF") · \(source.channels == 3 ? "RGB" : "Серый") · \(source.bits) бит")
                        .foregroundStyle(Graphite.cyan)
                    Divider()
                    Picker("Фильтр", selection: $mode) {
                        ForEach(StripMode.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item).disabled(source.bits == 16 && item.step != nil)
                        }
                    }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("BigTIFF", isOn: Binding(get: { required || big }, set: { big = $0 })).disabled(required)
                    Text("Без сжатия · \(ByteCountFormatter.string(fromByteCount: Int64(spec.stride*spec.h), countStyle: .file))")
                    Text("Слева уменьшенный оригинал. Экспорт сохранит полное разрешение и глубину каналов.")
                        .font(.callout).foregroundStyle(Graphite.label).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }.padding(16).frame(width: 246, height: 288, alignment: .leading).graphitePanel()
                    .disabled(model.task != nil)
            }
            HStack {
                if let task = model.task {
                    ProgressView().controlSize(.small)
                    Text(task)
                    Spacer()
                    Button("Отменить") { model.request?.cancel() }.keyboardShortcut(.cancelAction)
                } else {
                    Text(model.engineName).foregroundStyle(Graphite.cyan)
                    Spacer()
                    Button("Закрыть") { model.largePage = nil }.keyboardShortcut(.cancelAction)
                    Button("Экспорт TIFF", action: export).buttonStyle(PanelButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }.buttonStyle(PanelButton())
        }.padding(16).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
            .interactiveDismissDisabled(model.task != nil)
    }
}
