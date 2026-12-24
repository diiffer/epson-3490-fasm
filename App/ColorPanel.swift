import SwiftUI

struct ColorPanel: View {
    @ObservedObject var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Edits
    @State private var small: Frame?
    @State private var preview: Frame?
    @State private var original = false
    @State private var failure: String?

    init(model: Workspace) {
        self.model = model
        _draft = State(initialValue: model.edits)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Цветокоррекция", systemImage: "slider.horizontal.3").font(.title2.bold())
                Spacer()
                Toggle("До правок цвета", isOn: $original).toggleStyle(.button)
            }.padding(18)
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    Color(white: 0.13)
                    if let failure {
                        Text(failure).foregroundStyle(.white)
                    } else if let frame = original ? small : preview {
                        Image(decorative: frame.image, scale: 1).resizable().scaledToFit().padding(20)
                    } else { ProgressView() }
                }.frame(width: 472)
                VStack(alignment: .leading, spacing: 18) {
                    Text("Свет").font(.headline)
                    slider("Яркость", $draft.color.brightness)
                    slider("Контраст", $draft.color.contrast)
                    Divider()
                    Text("Цвет").font(.headline)
                    slider("Насыщенность", $draft.color.saturation)
                    slider("Теплота", $draft.color.warmth)
                    Spacer()
                    Button("Сбросить цвет") { draft.color = ColorSettings() }
                        .disabled(draft.color == ColorSettings())
                }.padding(20)
            }
            Divider()
            HStack {
                Text("Изменения применятся к полному снимку").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") {
                    dismiss()
                    model.apply(draft)
                }.keyboardShortcut(.defaultAction).buttonStyle(PanelButton(primary: true))
                    .disabled(preview == nil || draft == model.edits || failure != nil)
            }.padding(16)
        }.frame(width: 782, height: 565).background(Graphite.panel)
        .task {
            guard let source = model.original else { return }
            do {
                var layout = draft
                layout.color = ColorSettings()
                let base = layout
                small = try await Task.detached { try base.apply(to: source, maxSide: 1100) }.value
                refresh()
            } catch { failure = error.localizedDescription }
        }
        .onChange(of: draft.color) { _, _ in
            original = false
            refresh()
        }
    }

    private func refresh() {
        guard let small else { return }
        do {
            var change = Edits()
            change.color = draft.color
            preview = try change.apply(to: small)
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    private func slider(_ label: String, _ value: Binding<Double>) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Button("\(Int(value.wrappedValue))") { value.wrappedValue = 0 }
                    .buttonStyle(.plain).monospacedDigit().foregroundStyle(.secondary)
                    .help("Сбросить значение")
            }
            Slider(value: value, in: -100...100, step: 1).accessibilityLabel(label)
        }
    }
}
