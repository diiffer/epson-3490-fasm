import SwiftUI

struct Preferences: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var keys = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Сохранение", systemImage: "folder").font(.headline).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 12) {
                Text(model.folder.path(percentEncoded: false))
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                HStack {
                    Button("Выбрать папку…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        panel.directoryURL = model.folder
                        if panel.runModal() == .OK, let url = panel.url { model.folder = url }
                    }
                    Button("По умолчанию") { model.folder = Workspace.defaultFolder }
                        .disabled(model.folder == Workspace.defaultFolder)
                }.buttonStyle(PanelButton())
                Text("Сюда сохраняются сканы TIFF. При экспорте PNG и PDF можно выбрать другую папку.")
                    .font(.callout).foregroundStyle(Graphite.label).fixedSize(horizontal: false, vertical: true)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).graphitePanel()
            HStack {
                Label("Сканирование и обработка", systemImage: "slider.horizontal.3")
                Spacer()
                Button("Клавиши…") { keys = true }.buttonStyle(PanelButton())
                    .popover(isPresented: $keys) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Сочетания клавиш").font(.headline).foregroundStyle(accent)
                            ForEach(StudioAction.customizable,id: \.self) { action in
                                HStack {
                                    Text(action.rawValue)
                                    Spacer()
                                    Picker("",selection: Binding(get: { model.layout.key(for: action)! },
                                        set: { model.layout.assign($0,to: action) })) {
                                        ForEach(StudioOptions.keys,id: \.self) { Text("⌃⌘"+$0).tag($0) }
                                    }.labelsHidden().frame(width: 85)
                                }
                            }
                            Text("При совпадении команды обменяются клавишами.")
                                .foregroundStyle(Graphite.label).font(.caption)
                            Button("По умолчанию") { model.layout.shortcuts = StudioOptions().shortcuts }
                        }.padding(16).frame(width: 348)
                    }
            }
                .font(.headline).foregroundStyle(accent)
            Form {
                Picker("Разрешение", selection: $model.dpi) {
                    ForEach(scanner.dpi, id: \.self) { Text("\($0) dpi").tag($0) }
                }
                Toggle("Цепочка фильтров", isOn: $model.chainMode)
                Picker("Фильтр", selection: $model.filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.disabled(model.chainMode)
                Toggle("Обработка на Mac без Docker", isOn: $model.native)
                    .disabled(model.offline || model.showOCR || model.showPhotos || model.batchActive)
                Stepper("Процессы FASM · \(model.jobs)", value: $model.jobs, in: 1...8).disabled(model.native)
            }.padding(16).frame(maxWidth: .infinity).graphitePanel()
        }.padding(20).frame(width: 460).background(Graphite.base)
            .disabled(scanner.active || model.task != nil).preferredColorScheme(.dark)
    }
}
