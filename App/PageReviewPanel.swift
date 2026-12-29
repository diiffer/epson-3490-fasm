import SwiftUI

struct PageReviewPanel: View {
    @ObservedObject var model: Workspace
    let review: PageReview

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Проверка листа", systemImage: "doc.text.magnifyingglass")
                .font(.headline).foregroundStyle(accent)
            HStack(spacing: 16) {
                Image(decorative: review.preview.image, scale: 1)
                    .resizable().scaledToFit().frame(width: 188, height: 242)
                    .padding(10).background(Graphite.canvas, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 12) {
                    Label(review.kind, systemImage: "paintpalette").foregroundStyle(Graphite.cyan)
                    Label(review.soft ? "Возможно размытие" : "Явного размытия нет", systemImage: "viewfinder")
                        .foregroundStyle(review.soft ? accent : Graphite.label)
                    if let turns = review.turns {
                        if turns == 0 {
                            Label("Текст расположен прямо", systemImage: "text.alignleft")
                        } else {
                            Button(turns == 3 ? "Повернуть влево на 90°" : "Повернуть вправо на \(turns*90)°") {
                                model.review = nil
                                model.edit { edits in
                                    for _ in 0..<turns { edits.rotate(right: true) }
                                }
                            }.buttonStyle(PanelButton())
                        }
                    } else {
                        Label("Направление неясно", systemImage: "rotate.right")
                    }
                    Divider()
                    Label(review.duplicates.isEmpty ? "Похожих вкладок нет" : "Возможные дубли", systemImage: "doc.on.doc")
                    if !review.duplicates.isEmpty {
                        ScrollView {
                            Text(review.duplicates.joined(separator: "\n"))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 60)
                    }
                    Text("Оценка по превью. Проверь детали на оригинале.")
                        .font(.caption).foregroundStyle(Graphite.label)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(14).graphitePanel()
            HStack {
                Spacer()
                Button("Закрыть") { model.review = nil }.keyboardShortcut(.cancelAction)
                Button("Сравнить после очистки") {
                    model.review = nil
                    model.chainMode = false
                    model.filter = .smart
                    model.process()
                }.buttonStyle(PanelButton(primary: true))
            }.buttonStyle(PanelButton())
        }.padding(18).frame(width: 534).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
    }
}
