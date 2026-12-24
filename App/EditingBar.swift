import SwiftUI

struct EditingBar: View {
    @ObservedObject var model: Workspace
    @State private var showColor = false

    var body: some View {
        HStack(spacing: 11) {
            if model.cropping {
                Text("Выдели область на снимке").font(.callout)
                Spacer()
                Button("Отмена") { model.cropping = false }.keyboardShortcut(.cancelAction)
                Button("Обрезать") {
                    model.edit { $0.trim(model.cropRect) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return)
            } else {
                Button { model.analyze(.bounds) } label: { Label("Границы", systemImage: "viewfinder") }
                    .help("Найти границы документа через FASM")
                Button { model.analyze(.deskew) } label: { Label("Выровнять", systemImage: "level") }
                    .help("Выровнять наклон до 10° через FASM").accessibilityLabel("Выровнять")
                Button { model.beginCrop() } label: { Label("Обрезать", systemImage: "crop") }
                    .keyboardShortcut("k").help("Выбрать часть снимка")
                Button { model.edit { $0.rotate(right: false) } } label: { Image(systemName: "rotate.left") }
                    .help("Повернуть влево")
                Button { model.edit { $0.rotate(right: true) } } label: { Image(systemName: "rotate.right") }
                    .help("Повернуть вправо")
                Button { showColor = true } label: { Label("Цвет", systemImage: "slider.horizontal.3") }
                    .keyboardShortcut("l").help("Яркость, контраст, насыщенность и теплота")
                    .sheet(isPresented: $showColor) { ColorPanel(model: model) }
                Divider().frame(height: 16)
                Button { model.undoEdit() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z").disabled(model.history.isEmpty).help("Отменить правку")
                Button { model.apply(Edits()) } label: { Text("Сбросить") }
                    .disabled(model.edits == Edits()).help("Вернуть исходный снимок")
                Spacer()
                Text(model.title).layoutPriority(-1).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
        }.buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 42)
        .scanGlass().padding(.horizontal, 12).padding(.vertical, 7)
    }
}

extension View {
    @ViewBuilder func scanAction() -> some View {
        if #available(macOS 26, *) { self.buttonStyle(.glassProminent) }
        else { self.buttonStyle(.borderedProminent) }
    }

    @ViewBuilder func scanControls() -> some View {
        if #available(macOS 26, *) { self.buttonStyle(.glass) }
        else { self.buttonStyle(.bordered) }
    }

    @ViewBuilder func scanGlass() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}
