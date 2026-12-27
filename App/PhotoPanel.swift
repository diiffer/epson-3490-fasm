import SwiftUI

struct PhotoPanel: View {
    @ObservedObject var model: Workspace
    let source: Frame
    @Environment(\.dismiss) private var dismiss
    @State private var boxes = [PhotoBox]()
    @State private var selected = 0
    @State private var amount = 0.0
    @State private var format = PhotoFormat.tiff
    @State private var openTabs = true
    @State private var rgb: PhotoRGB?
    @State private var preview: Frame?
    @State private var message = ""
    @State private var finding = false
    @State private var request: ScanRequest?
    @State private var failure: String?
    @State private var confirm = false

    private var active: PhotoBox? { boxes.indices.contains(selected) ? boxes[selected] : nil }
    private var count: Int { boxes.filter(\.included).count }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle").foregroundStyle(Graphite.cyan).font(.title2)
                Text("Печатные фотографии").font(.headline)
                Spacer()
                Button {
                    if boxes.isEmpty { detect() } else { confirm = true }
                } label: { Label("Найти рамки", systemImage: "viewfinder") }
                    .disabled(finding || model.native).help("Определить границы и наклон на FASM")
                Divider().frame(height: 15)
                Button(action: add) { Label("Добавить", systemImage: "plus") }
                    .disabled(finding || boxes.count >= 16 || min(source.w, source.h) < 12)
                Button { dismiss() } label: { Image(systemName: "xmark").padding(6) }
                    .keyboardShortcut(.cancelAction).help("Закрыть")
            }.buttonStyle(.plain).padding(.horizontal, 7).frame(height: 32)
            HStack(spacing: 8) {
                VStack(spacing: 0) {
                    PhotoBoard(source: source, boxes: $boxes, selected: $selected).padding(14)
                    Divider()
                    HStack(spacing: 8) {
                        if finding { ProgressView().controlSize(.small) }
                        Text(message.isEmpty ? "Перетащи рамку или измени её размер за угол" : message)
                            .foregroundStyle(Graphite.label).lineLimit(2)
                        Spacer()
                        Text("\(count) / \(boxes.count)").monospacedDigit()
                    }.padding(.horizontal, 12).frame(height: 43)
                }.graphitePanel()
                inspector.frame(width: 277).graphitePanel()
            }
            HStack(spacing: 14) {
                Picker("Формат", selection: $format) {
                    ForEach(PhotoFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).fixedSize()
                Toggle("Открыть во вкладках", isOn: $openTabs).toggleStyle(.checkbox)
                Spacer()
                Button(action: export) {
                    Label("Сохранить · \(count)", systemImage: "square.and.arrow.up")
                }.buttonStyle(PanelButton(primary: true)).disabled(finding || count == 0)
                    .keyboardShortcut(.defaultAction)
            }.padding(.leading, 7)
        }.padding(12).frame(width: 870, height: 566)
        .background(Graphite.base).preferredColorScheme(.dark).tint(accent)
        .onAppear {
            if model.native {
                add()
                message = "Ручной режим. Для автопоиска и RGB выбери FASM."
            } else { detect() }
        }
        .onDisappear { stop() }
        .task(id: active) {
            stopPreview()
            guard let box = active else { return }
            do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
            update(box)
        }
        .onChange(of: amount) { _, _ in
            guard let rgb else { return }
            do { preview = try rgb.restore(rgb.frame, amount: amount) }
            catch { failure = error.localizedDescription }
        }
        .confirmationDialog("Заменить текущие рамки результатом поиска?", isPresented: $confirm,
                            titleVisibility: .visible) {
            Button("Найти заново") { detect() }
        }
        .alert("Фотографии", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("Закрыть") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var inspector: some View {
        VStack(spacing: 10) {
            HStack {
                Button { selected -= 1 } label: { Image(systemName: "chevron.left") }.disabled(selected == 0)
                Spacer()
                Text(active == nil ? "Предпросмотр" : "Фото \(selected + 1) из \(boxes.count)").fontWeight(.medium)
                Spacer()
                Button { selected += 1 } label: { Image(systemName: "chevron.right") }.disabled(selected+1 >= boxes.count)
            }.buttonStyle(.plain)
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Graphite.base)
                if let preview {
                    Image(decorative: preview.image, scale: 1).resizable().scaledToFit().padding(6)
                } else if active != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "photo.stack").font(.largeTitle).foregroundStyle(Graphite.label)
                }
            }
            if let box = active {
                HStack {
                    Toggle("Сохранить", isOn: Binding(get: { box.included }, set: { include($0) }))
                        .toggleStyle(.checkbox)
                    Spacer()
                    Text("\(Int(box.size.width.rounded())) × \(Int(box.size.height.rounded()))")
                        .monospacedDigit().foregroundStyle(Graphite.label)
                    Button { remove() } label: { Image(systemName: "trash") }.buttonStyle(.plain).help("Удалить рамку")
                }
                HStack {
                    Text("Угол")
                    Slider(value: Binding(get: { box.degrees }, set: { rotate($0) }), in: -20...20)
                    Button(String(format: "%.1f°", box.degrees)) { rotate(0) }
                        .buttonStyle(.plain).monospacedDigit().frame(width: 46).help("Сбросить угол")
                }
            }
            Divider()
            HStack {
                Text("RGB").font(.caption.monospaced()).foregroundStyle(Graphite.cyan)
                Spacer()
                Text("Восстановление цвета").font(.callout)
            }
            PhotoChart(bins: rgb?.bins ?? []).frame(height: 52)
            HStack {
                Slider(value: $amount, in: 0...1).disabled(rgb == nil)
                Button("\(Int((amount*100).rounded()))%") { amount = 0 }
                    .buttonStyle(.plain).monospacedDigit().frame(width: 42).help("Показать исходные цвета")
            }
            Text("Для всех выбранных фото").font(.caption).foregroundStyle(Graphite.label)
        }.padding(14)
    }

    private func stop() {
        request?.cancel()
        if let request, model.request === request { model.request = nil }
        request = nil
    }

    private func stopPreview() {
        if !finding { stop() }
        rgb = nil
        preview = nil
    }

    private func detect() {
        guard !model.native else { return }
        stop()
        finding = true
        message = "Поиск фотографий · FASM"
        let job = ScanRequest(), jobs = UInt8(model.jobs)
        request = job
        model.request = job
        model.queue.async {
            let result = Result { try PhotoBox.detect(source, backend: model.backend, job: job, jobs: jobs) }
            DispatchQueue.main.async {
                guard request === job else { return }
                stop()
                finding = false
                do {
                    let found = try result.get()
                    if !found.isEmpty { selected = 0; boxes = found }
                    message = found.isEmpty ? "Границы не найдены. Добавь рамку вручную." : ""
                } catch { message = "Автопоиск недоступен. Проверь Docker или добавь рамку вручную." }
            }
        }
    }

    private func update(_ box: PhotoBox) {
        guard !finding, model.task == nil, active == box else { return }
        let job = ScanRequest(), jobs = UInt8(model.jobs), native = model.native
        request = job
        model.request = job
        model.queue.async {
            do {
                let frame = try box.extract(source, maxSide: 800)
                DispatchQueue.main.async { if request === job { preview = frame } }
                if native {
                    DispatchQueue.main.async { if request === job { stop() } }
                    return
                }
                let levels = try PhotoRGB(frame, backend: model.backend, job: job, jobs: jobs)
                DispatchQueue.main.async {
                    guard request === job else { return }
                    stop()
                    rgb = levels
                    do { preview = try levels.restore(frame, amount: amount) }
                    catch { failure = error.localizedDescription }
                }
            } catch {
                DispatchQueue.main.async {
                    guard request === job else { return }
                    stop()
                    amount = 0
                    message = "Нет гистограммы RGB. Проверь Docker и размер рамки."
                }
            }
        }
    }

    private func add() {
        let w = CGFloat(source.w), h = CGFloat(source.h)
        boxes.append(PhotoBox(center: CGPoint(x: w/2, y: h/2),
                              size: CGSize(width: max(12, w*0.45), height: max(12, h*0.45))))
        selected = boxes.count - 1
        message = ""
    }

    private func remove() {
        boxes.remove(at: selected)
        selected = max(0, min(selected, boxes.count-1))
    }

    private func include(_ value: Bool) {
        guard active != nil else { return }
        boxes[selected].included = value
    }

    private func rotate(_ angle: Double) {
        guard active != nil else { return }
        boxes[selected].degrees = angle
    }

    private func export() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.folder
        panel.prompt = "Сохранить здесь"
        panel.message = "Фотографии получат имена Photo-0001, Photo-0002 и далее."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        stop()
        model.enqueuePhotos(boxes, amount: amount, format: format, openTabs: openTabs, folder: url)
        if let error = model.error { failure = error; model.error = nil }
        else { dismiss() }
    }
}

private struct PhotoChart: View {
    let bins: [[Int]]
    var body: some View {
        Canvas { ctx, size in
            for (values, color) in zip(bins, [Color.red, .green, .blue]) {
                var path = Path()
                let peak = log1p(Double(values.max() ?? 1))
                for (i, n) in values.enumerated() {
                    let point = CGPoint(x: CGFloat(i)*size.width/255, y: size.height*(1-log1p(Double(n))/peak))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                ctx.stroke(path, with: .color(color.opacity(0.85)), lineWidth: 1.3)
            }
        }.padding(5).background(Graphite.base, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct PhotoBoard: View {
    let source: Frame
    @Binding var boxes: [PhotoBox]
    @Binding var selected: Int
    @State private var start: PhotoBox?

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / CGFloat(source.w), geo.size.height / CGFloat(source.h))
            ZStack(alignment: .topLeading) {
                Image(decorative: source.image, scale: 1).resizable()
                ForEach(Array(boxes.enumerated()), id: \.element.id) { i, box in
                    outline(box, index: i, scale: scale)
                }
            }
            .frame(width: CGFloat(source.w)*scale, height: CGFloat(source.h)*scale)
            .coordinateSpace(name: "sheet")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.clipped()
    }

    private func outline(_ box: PhotoBox, index: Int, scale: CGFloat) -> some View {
        let color = index == selected ? accent : box.included ? Graphite.cyan : Graphite.label
        return Rectangle().fill(color.opacity(index == selected ? 0.1 : 0.04))
            .overlay(Rectangle().stroke(color, style: StrokeStyle(lineWidth: 2, dash: box.included ? [] : [5,4])))
            .frame(width: box.size.width*scale, height: box.size.height*scale)
            .contentShape(Rectangle())
            .gesture(drag(box, index: index, scale: scale, resize: false))
            .overlay(alignment: .topLeading) {
                Text("\(index+1)").font(.caption.bold()).foregroundStyle(.black)
                    .padding(5).background(color, in: RoundedRectangle(cornerRadius: 4))
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                if index == selected {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption.bold())
                        .foregroundStyle(.black).frame(width: 23, height: 23)
                        .background(color, in: RoundedRectangle(cornerRadius: 5))
                        .gesture(drag(box, index: index, scale: scale, resize: true))
                }
            }
            .rotationEffect(.degrees(box.degrees))
            .position(x: box.center.x*scale, y: box.center.y*scale)
            .zIndex(index == selected ? 1 : 0)
    }

    private func drag(_ box: PhotoBox, index: Int, scale: CGFloat, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("sheet"))
            .onChanged { value in
                guard boxes.indices.contains(index), boxes[index].id == box.id, scale > 0 else { return }
                if start?.id != box.id { start = box }
                guard let original = start else { return }
                selected = index
                let dx = value.translation.width / scale, dy = value.translation.height / scale
                let w = CGFloat(source.w), h = CGFloat(source.h)
                var next = original
                if resize {
                    let c = cos(original.radians), s = sin(original.radians)
                    let width = min(w, max(12, original.size.width + dx*c + dy*s))
                    let height = min(h, max(12, original.size.height + dy*c - dx*s))
                    let u = (width-original.size.width)/2, v = (height-original.size.height)/2
                    next.size = CGSize(width: width, height: height)
                    next.center.x += u*c - v*s
                    next.center.y += u*s + v*c
                } else {
                    next.center.x += dx
                    next.center.y += dy
                }
                next.center.x = min(w, max(0, next.center.x))
                next.center.y = min(h, max(0, next.center.y))
                boxes[index] = next
            }.onEnded { _ in start = nil }
    }
}
