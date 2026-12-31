import SwiftUI

struct WorkspaceTabs: View {
    @ObservedObject var model: Workspace

    var body: some View {
        HStack(spacing: 3) {
            tab(false, "Сканер", "scanner")
            tab(true, "PDF", "doc.on.doc")
        }.padding(4).frame(height: 42).graphitePanel()
    }

    private func tab(_ pdf: Bool, _ title: String, _ icon: String) -> some View {
        let active = model.showPages == pdf
        return Button { model.showPages = pdf } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(active ? Graphite.cyan : Graphite.label)
                Text(title).fontWeight(.medium)
                if pdf && model.pdfChanged { Circle().fill(accent).frame(width: 6, height: 6) }
            }
            .foregroundStyle(active ? accent : Graphite.label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(active ? Graphite.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).keyboardShortcut(pdf ? "2" : "1")
    }
}

struct PagesView: View {
    @ObservedObject var model: Workspace
    @State private var editing = false
    @State private var clearing = false
    @State private var splitting = false
    @State private var confirmSplit = false
    @State private var splitMode = PDFSplit.interval
    @State private var splitValue = "1"
    private var cropping: Bool {
        get { model.pdfCropping }
        nonmutating set { model.pdfCropping = newValue }
    }
    @State private var box = CGRect.zero
    @State private var zoom: CGFloat = 1
    @State private var targeted = false
    @State private var compress = false
    private var empty: Bool { model.pages.isEmpty }
    private var current: SheetPage? { model.pageIndex.map { model.pages[$0] } }

    var body: some View {
        GeometryReader { geo in
            let width = model.layout.width(geo.size.width)
            HStack(spacing: 0) {
                VStack(spacing: 6) {
                    WorkspaceTabs(model: model)
                    thumbnails
                }.frame(width: width).disabled(cropping)
                PanelGrip(vertical: true, size: width, maximum: min(414,geo.size.width-670), value: $model.layout.sidebar)
                VStack(spacing: 6) {
                    VStack(spacing: 0) {
                        toolbar
                        Divider()
                        ZStack {
                            Graphite.canvas
                            if let current {
                                PDFCanvas(page: current, zoom: $zoom, cropping: cropping, box: $box)
                                    .id(current.id)
                            } else { emptyView }
                        }
                        .overlay {
                            if targeted { RoundedRectangle(cornerRadius: 8).stroke(accent, lineWidth: 2).padding(8) }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !cropping, model.task == nil, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
                            model.importPages(urls)
                            return true
                        } isTargeted: { targeted = $0 }
                    }.graphitePanel()
                    footer.graphitePanel()
                }
            }
        }
        .onChange(of: model.focusedPage) { _, _ in zoom = 1 }
        .disabled(model.task != nil)
        .confirmationDialog("Начать новый PDF? Черновик и история будут очищены.", isPresented: $clearing,
                            titleVisibility: .visible) {
            Button("Очистить черновик", role: .destructive) { model.clearPDF() }
        }
        .sheet(isPresented: $editing, onDismiss: { model.editionDirty = false }) {
            EditionPanel(pages: model.pages, initial: model.pageIndex ?? 0, dirty: $model.editionDirty)
        }
        .sheet(isPresented: $splitting, onDismiss: {
            if confirmSplit {
                confirmSplit = false
                model.exportParts(mode: splitMode, value: splitValue)
            }
        }) { splitSheet }
    }

    private var thumbnails: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Страницы", systemImage: "rectangle.grid.2x2").fontWeight(.medium)
                Text("\(model.pages.count)").foregroundStyle(Graphite.label)
                Spacer()
                OCRButton(model: model).disabled(empty)
                Button { model.openPDF() } label: { Image(systemName: "plus") }
                    .help("Добавить PDF или изображения (⌘O)").keyboardShortcut("o")
                Menu {
                    Button("Добавить файлы…") { model.openPDF() }
                    Button("Чередовать с файлом…") { model.openPDF(alternating: true) }.disabled(empty)
                    Button("Чередовать с обратной стопкой…") { model.openPDF(alternating: true, reverse: true) }.disabled(empty)
                    Divider()
                    Button("Выбрать все") { model.selectedPages = Set(model.pages.map(\.id)) }
                        .keyboardShortcut("a").disabled(empty)
                    Button("Новый PDF…") { clearing = true }.disabled(!model.canClearPDF)
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 42)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                        ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                            PDFTile(model: model, page: page, number: index+1).id(page.id)
                        }
                    }.padding(12)
                }.onChange(of: model.focusedPage, initial: true) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
            Divider()
            Button { model.openPDF() } label: {
                Label("Добавить файлы", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
            }.buttonStyle(PanelButton()).padding(12)
        }.graphitePanel()
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.on.doc").font(.system(size: 44, weight: .light)).foregroundStyle(Graphite.cyan)
            Text("Собери документ").font(.title3.weight(.medium))
            Text("Перетащи сюда PDF или изображения").foregroundStyle(Graphite.label)
            Button("Добавить файлы…") { model.openPDF() }.buttonStyle(PanelButton(primary: true)).padding(.top, 5)
            Button("К сканеру") { model.showPages = false }.buttonStyle(.plain).foregroundStyle(Graphite.label)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 15) {
            if cropping {
                Text("Выдели область на странице").foregroundStyle(Graphite.label)
                Spacer()
                Button("Отмена") { cropping = false }.keyboardShortcut(.cancelAction)
                Button("Обрезать") {
                    model.editPages(crop: box)
                    cropping = false
                }.buttonStyle(PanelButton(primary: true)).keyboardShortcut(.defaultAction).disabled(box.isEmpty)
            } else {
                Button { model.undoPDF() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z").help("Отменить").disabled(model.pdfUndo.isEmpty)
                Button { model.undoPDF(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).help("Повторить").disabled(model.pdfRedo.isEmpty)
                Divider().frame(height: 17)
                Group {
                    Button { model.editPages(turns: -1) } label: { Image(systemName: "rotate.left") }.help("Повернуть влево")
                    Button { model.editPages(turns: 1) } label: { Image(systemName: "rotate.right") }.help("Повернуть вправо")
                    Button {
                        zoom = 1
                        box = .zero
                        cropping = true
                    } label: { Label("Обрезать", systemImage: "crop") }.keyboardShortcut("k").disabled(model.selectedPages.count != 1)
                    Button { model.editPages(duplicate: true) } label: { Image(systemName: "plus.square.on.square") }
                        .help("Дублировать").keyboardShortcut("d")
                    Button { model.deletePages() } label: { Image(systemName: "trash") }.help("Удалить из PDF").keyboardShortcut(.delete, modifiers: [])
                }.disabled(model.selectedPages.isEmpty)
                Button { editing = true } label: { Image(systemName: "doc.richtext") }
                    .keyboardShortcut("f").disabled(empty)
                    .help("Поиск, пометки, подпись, удаление данных и печать (⌘F)")
                    .accessibilityLabel("Инструменты PDF")
                Spacer()
                Menu {
                    Button("Инструменты PDF…") { editing = true }
                    Divider()
                    Button("Извлечь выбранные в PDF…") { model.savePDF(extract: true, compress: compress) }
                    Button("Разделить документ…") { splitting = true }
                    Divider()
                    Button("Выбранные в PNG…") { model.exportParts(format: "png") }
                    Button("Выбранные в JPEG…") { model.exportParts(format: "jpg") }
                    Divider()
                    Toggle("Сжимать снимки при сохранении PDF", isOn: $compress)
                } label: { Label("Экспорт", systemImage: "square.and.arrow.up") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(empty)
                Button("Сохранить PDF…") { model.savePDF(compress: compress) }
                    .buttonStyle(PanelButton(primary: true)).keyboardShortcut("s").disabled(empty)
            }
        }.buttonStyle(.plain).foregroundStyle(Graphite.label).lineLimit(1).padding(.horizontal, 14).frame(height: 46)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let task = model.task {
                ProgressView().controlSize(.small)
                Text(task)
            } else if cropping {
                Text("Обрезка скрывает поля. Для удаления конфиденциальных данных она не подходит.")
            } else if let i = model.pageIndex, let current {
                Text("\(i+1) / \(model.pages.count)").monospacedDigit()
                Text("Выбрано · \(model.selectedPages.count)")
                Text("\(Int((current.size.width*25.4/72).rounded())) × \(Int((current.size.height*25.4/72).rounded())) мм")
                Spacer()
                Text(model.pdfNote).truncationMode(.middle)
                Button { zoom = max(1, zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }.disabled(zoom == 1)
                Button(zoom == 1 ? "Вписать" : "\(Int(zoom*100))%") { zoom = 1 }
                Button { zoom = min(5, zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }.disabled(zoom >= 5)
            } else { Text("PDF · Локальная обработка") }
            if empty || cropping || model.task != nil { Spacer() }
        }.lineLimit(1).padding(.horizontal, 14).frame(height: 34).buttonStyle(.plain).foregroundStyle(Graphite.label)
    }

    private var splitSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Разделить документ", systemImage: "scissors").font(.headline)
            Picker("Способ", selection: $splitMode) {
                ForEach(PDFSplit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if splitMode != .bookmarks {
                TextField(splitMode == .ranges ? "1-3, 4, 5-7" : "Число", text: $splitValue)
            }
            Text(splitMode == .size ? "Размер примерный. Отдельная страница может быть больше лимита." :
                 splitMode == .ranges ? "Каждый диапазон через запятую станет отдельным PDF." :
                 splitMode == .bookmarks ? "Новая часть начинается с каждой закладки первого уровня." :
                 "Части сохранятся отдельными файлами в новой папке.")
                .foregroundStyle(Graphite.label).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Отмена") { splitting = false }.keyboardShortcut(.cancelAction)
                Button("Продолжить…") {
                    confirmSplit = true
                    splitting = false
                }.keyboardShortcut(.defaultAction).buttonStyle(PanelButton(primary: true))
            }
        }.padding(22).frame(width: 430).background(Graphite.panel)
    }
}

private struct PDFTile: View {
    @ObservedObject var model: Workspace
    let page: SheetPage
    let number: Int
    @State private var target = false
    private var selected: Bool { model.selectedPages.contains(page.id) }

    var body: some View {
        VStack(spacing: 7) {
            Image(decorative: page.thumbnail, scale: 1).resizable().scaledToFit()
                .frame(width: 92, height: 118).shadow(radius: 3)
            Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(selected ? accent : Graphite.label)
        }.padding(.vertical, 8).frame(maxWidth: .infinity)
        .background(selected ? Graphite.selected : Graphite.canvas, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(target ? Graphite.cyan : selected ? accent : Graphite.line))
        .contentShape(Rectangle())
        .onTapGesture {
            let keys = NSEvent.modifierFlags
            model.choose(page.id, extend: keys.contains(.command), range: keys.contains(.shift))
        }
        .help("Страница \(number) · ⌘ для выбора нескольких, ⇧ для диапазона")
        .draggable(page.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let id = UUID(uuidString: text) else { return false }
            model.movePages(id, to: page.id)
            return true
        } isTargeted: { target = $0 }
    }
}

private struct PDFCanvas: View {
    let page: SheetPage
    @Binding var zoom: CGFloat
    let cropping: Bool
    @Binding var box: CGRect
    @State private var preview: CGImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            let scale = min((geo.size.width-52)/page.size.width, (geo.size.height-52)/page.size.height) * zoom
            let w = page.size.width * scale
            let h = page.size.height * scale
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Image(decorative: preview ?? page.thumbnail, scale: 1).resizable()
                        .frame(width: w, height: h).shadow(color: .black.opacity(0.35), radius: 12)
                    if cropping { cropOverlay(w, h) }
                    if failed { Text("Не удалось загрузить предпросмотр").padding(8).background(Graphite.panel) }
                }.padding(26).frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }.id(cropping)
        }
        .task(id: zoom) {
            let side = min(4096, 2000 * zoom)
            let item = page
            let result = await Task.detached(priority: .userInitiated) {
                autoreleasepool { try? item.render(maxSide: side).image }
            }.value
            guard !Task.isCancelled else { return }
            preview = result
            failed = result == nil
        }
    }

    private func cropOverlay(_ w: CGFloat, _ h: CGFloat) -> some View {
        let rect = box.applying(CGAffineTransform(scaleX: w, y: h))
        return ZStack(alignment: .topLeading) {
            Path { p in
                if !box.isEmpty { p.addRect(CGRect(x: 0, y: 0, width: w, height: h)); p.addRect(rect) }
            }.fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
            Rectangle().stroke(accent, lineWidth: 2).frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }.frame(width: w, height: h).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { d in
            let area = CGRect(origin: d.startLocation, size: d.translation).standardized
                .intersection(CGRect(x: 0, y: 0, width: w, height: h))
            if area.width > 4 && area.height > 4 {
                box = area.applying(CGAffineTransform(scaleX: 1/w, y: 1/h))
            }
        })
    }
}
