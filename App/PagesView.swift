import SwiftUI

struct PagesView: View {
    @ObservedObject var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var clearing = false
    @State private var removing = false
    @State private var selected: UUID?
    private var index: Int? { model.pages.firstIndex { $0.id == selected } }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Label("Страницы PDF", systemImage: "doc.on.doc").font(.title2.bold())
                Spacer()
                Text("Всего: \(model.pages.count)").foregroundStyle(.secondary)
                Button("Новый PDF") { clearing = true }.disabled(model.pages.isEmpty)
                    .confirmationDialog("Очистить черновик? Исходные файлы останутся.", isPresented: $clearing, titleVisibility: .visible) {
                        Button("Очистить черновик", role: .destructive) {
                            model.pages.removeAll()
                            model.pdfChanged = false
                            selected = nil
                        }
                    }
                Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if model.pages.isEmpty {
                ContentUnavailableView("Здесь появятся страницы", systemImage: "doc.badge.plus",
                    description: Text("Открой снимок или отсканируй лист, затем нажми «В PDF»."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 16) {
                        ForEach(Array(model.pages.enumerated()), id: \.element.id) { i, page in
                            Button { selected = page.id } label: {
                                VStack {
                                    Image(decorative: page.thumbnail, scale: 1).resizable().scaledToFit()
                                        .frame(width: 126, height: 158).shadow(radius: 2)
                                    Text("Страница \(i+1)").font(.caption)
                                }.padding(9).background(selected == page.id ? accent.opacity(0.14) : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected == page.id ? accent : .clear, lineWidth: 2))
                            }.buttonStyle(.plain)
                        }
                    }.padding(5)
                }
            }
            HStack {
                Button { move(-1) } label: { Label("Раньше", systemImage: "arrow.left") }.disabled((index ?? 0) <= 0)
                Button { move(1) } label: { Label("Позже", systemImage: "arrow.right") }
                    .disabled((index ?? model.pages.count) >= model.pages.count-1)
                Button(role: .destructive) { removing = true } label: { Label("Удалить", systemImage: "trash") }
                    .disabled(index == nil)
                    .confirmationDialog("Удалить страницу из PDF?", isPresented: $removing) {
                        Button("Удалить страницу", role: .destructive) {
                            if let i = index {
                                model.pages.remove(at: i)
                                selected = model.pages.last?.id
                                model.pdfChanged = !model.pages.isEmpty
                            }
                        }
                    }
                Spacer()
                Button("Сохранить PDF…") {
                    dismiss()
                    DispatchQueue.main.async { model.savePDF() }
                }.disabled(model.pages.isEmpty).buttonStyle(PanelButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 700, height: 510).background(Graphite.panel).onAppear { selected = model.pages.last?.id }
    }

    private func move(_ step: Int) {
        guard let i = index, model.pages.indices.contains(i+step) else { return }
        withAnimation { model.pages.swapAt(i, i+step) }
        model.pdfChanged = true
    }
}
