import SwiftUI

struct EditingBar: View {
    @ObservedObject var model: Workspace
    @State private var showColor = false

    var body: some View {
        HStack(spacing: 10) {
            if model.cropping {
                Text("Выдели область на снимке").font(.callout)
                Spacer()
                Button("Отмена") { model.cropping = false }.keyboardShortcut(.cancelAction)
                Button("Обрезать") {
                    model.edit { $0.trim(model.cropRect) }
                }.buttonStyle(PanelButton(primary: true)).keyboardShortcut(.return)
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
                    .keyboardShortcut("z").disabled(model.active?.history.isEmpty != false).help("Отменить правку")
                Button { model.redoEdit() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(model.active?.future.isEmpty != false).help("Повторить правку (⇧⌘Z)")
                Button { model.apply(Edits()) } label: { Text("Сбросить") }
                    .disabled(model.edits == Edits()).help("Вернуть исходный снимок")
                Spacer()
                OCRButton(model: model)
            }
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).padding(.horizontal, 18).frame(height: 42)
        .background(Graphite.panel)
    }
}
