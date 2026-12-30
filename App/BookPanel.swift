import SwiftUI

struct BookPanel: View {
    @ObservedObject var model: Workspace
    let spread: BookSpread
    @State private var options: BookOptions
    @State private var number: String

    private var start: Int? {
        guard let n = Int(number), (1...99998).contains(n) else { return nil }
        return n
    }

    init(model: Workspace, spread: BookSpread) {
        self.model = model
        self.spread = spread
        _options = State(initialValue: BookOptions(fraction: spread.fraction))
        _number = State(initialValue: String(min(99998,model.pages.count+1)))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Разворот книги", systemImage: "book").font(.headline).foregroundStyle(accent)
                Spacer()
                Text(spread.detected ? "Проверь сгиб и порядок страниц" : "Сгиб не найден уверенно. Укажи его вручную.")
                    .foregroundStyle(Graphite.label)
            }
            HStack(spacing: 8) {
                VStack(spacing: 10) {
                    board
                    Divider()
                    HStack {
                        Text("Сгиб")
                        Slider(value: $options.fraction, in: 0.15...0.85)
                        Text(options.fraction, format: .percent.precision(.fractionLength(1))).monospacedDigit()
                        Button { options.fraction = spread.fraction } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }.buttonStyle(.plain).help("Вернуть начальное положение")
                    }
                }.padding(14).graphitePanel()
                VStack(alignment: .leading, spacing: 14) {
                    Label("Порядок", systemImage: "arrow.left.arrow.right").foregroundStyle(Graphite.cyan)
                    Picker("Порядок", selection: $options.reversed) {
                        Text("Слева").tag(false)
                        Text("Справа").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    Divider()
                    Toggle("Ослабить тень сгиба", isOn: $options.shadow)
                    Toggle("Выровнять строки", isOn: $options.straighten)
                    Toggle("Номера страниц", isOn: $options.numbered)
                    if options.numbered {
                        HStack {
                            Text("Начать с")
                            TextField("Номер", text: $number)
                                .frame(width: 62)
                            Stepper("", value: Binding(get: { start ?? 1 }, set: { number = String($0) }),
                                    in: 1...99998).labelsHidden()
                        }
                    }
                    Spacer()
                    Text("В PDF добавятся две страницы. Для поиска по тексту нажми ⇧⌘T на вкладке PDF.")
                        .font(.callout).foregroundStyle(Graphite.label).fixedSize(horizontal: false, vertical: true)
                }.padding(14).frame(width: 222, alignment: .leading).graphitePanel()
            }.frame(height: 344)
            HStack {
                Text("Исходный снимок останется во вкладке").font(.callout).foregroundStyle(Graphite.label)
                Spacer()
                Button("Отмена") { model.book = nil }.keyboardShortcut(.cancelAction)
                Button("Добавить в PDF") {
                    var value = options
                    value.start = start ?? 1
                    model.addBook(value)
                }
                    .buttonStyle(PanelButton(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(options.numbered && start == nil)
            }.buttonStyle(PanelButton())
        }.padding(16).frame(width: 750).background(Graphite.base).tint(accent).preferredColorScheme(.dark)
    }

    private var board: some View {
        GeometryReader { geo in
            let frame = spread.preview
            let scale = min(geo.size.width/CGFloat(frame.w),geo.size.height/CGFloat(frame.h))
            let w = CGFloat(frame.w)*scale, h = CGFloat(frame.h)*scale
            let x = w*options.fraction
            ZStack(alignment: .topLeading) {
                Image(decorative: frame.image, scale: 1).resizable().frame(width: w, height: h)
                Rectangle().fill(.black.opacity(0.45)).frame(width: 4, height: h).offset(x: x-2)
                Rectangle().fill(accent).frame(width: 2, height: h).offset(x: x-1)
                Image(systemName: "arrow.left.and.right.circle.fill").font(.title)
                    .foregroundStyle(accent, Graphite.base).position(x: x, y: h/2)
                ForEach(0..<2, id: \.self) { i in
                    let order = options.reversed ? 1-i : i
                    Text(String((options.numbered ? (start ?? 1) : 1) + order)).font(.caption.monospaced())
                        .padding(5).background(Graphite.base, in: RoundedRectangle(cornerRadius: 5))
                        .position(x: i == 0 ? x/2 : (w+x)/2, y: 17)
                }
            }.frame(width: w, height: h).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    options.fraction = min(0.85,max(0.15,$0.location.x/w))
                })
                .position(x: geo.size.width/2, y: geo.size.height/2)
        }
    }
}
