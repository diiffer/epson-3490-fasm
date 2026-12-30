import SwiftUI

struct FilterPanel: View {
    @ObservedObject var model: Workspace
    let compact: Bool
    @State private var showHistogram = true
    private var canAnalyze: Bool { model.source != nil && !model.showingBed && !model.cropping }
    private var brightness: Brightness? { canAnalyze && showHistogram ? model.active?.brightness : nil }

    var body: some View {
        VStack(spacing: 3) {
            analysis
            HStack(spacing: 3) {
                modeButton("Фильтр", chain: false)
                modeButton("Цепочка", chain: true)
            }.padding(3).background(Graphite.base, in: RoundedRectangle(cornerRadius: 8))
                .padding(.bottom, 4)
            if model.chainMode {
                chainControls
            } else {
                singleFilter
            }
        }
    }

    private func modeButton(_ title: String, chain: Bool) -> some View {
        let active = model.chainMode == chain
        return Button { model.chainMode = chain } label: {
            HStack(spacing: 6) {
                Image(systemName: chain ? "link" : "camera.filters")
                    .foregroundStyle(active ? Graphite.cyan : Graphite.label)
                Text(title)
            }
            .foregroundStyle(active ? accent : Graphite.label)
            .frame(maxWidth: .infinity).frame(height: 27)
            .background(active ? Graphite.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var analysis: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    showHistogram = true
                    model.autoEnhance()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                        Text("Автоулучшение").minimumScaleFactor(0.9)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }.help("Подобрать обработку по яркости снимка и сравнить результат с оригиналом")
                Divider().frame(height: 15)
                Button {
                    if model.active?.brightness == nil {
                        showHistogram = true
                        model.analyze(.histogram)
                    } else { showHistogram.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chart.bar.fill")
                        Text("Гистограмма").minimumScaleFactor(0.9)
                    }.foregroundStyle(brightness == nil ? Graphite.label : Graphite.cyan)
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                }.help(brightness == nil ? "Показать яркость исходного превью" : "Скрыть гистограмму")
            }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).lineLimit(1)
                .frame(height: 31)
            Divider()
            HStack(spacing: 5) {
                Button { model.reviewPage() } label: {
                    Label("Проверить лист", systemImage: "doc.text.magnifyingglass").minimumScaleFactor(0.85)
                }.help("Цвет, резкость, поворот и похожие открытые страницы")
                Spacer()
                Divider().frame(height: 15)
                Spacer()
                Button(action: model.findBook) {
                    Label("Книга", systemImage: "book")
                }.help("Разделить разворот на две страницы PDF")
                    .disabled(model.batchActive)
            }.font(.system(size: 12, weight: .medium)).buttonStyle(.plain).lineLimit(1)
                .foregroundStyle(Graphite.cyan).frame(height: 28).padding(.horizontal, 8)
            if let brightness {
                let otsu = brightness.otsu
                BrightnessChart(bins: brightness.bins, otsu: otsu).frame(height: compact ? 30 : 46)
                HStack {
                    Text("0")
                    Spacer()
                    if model.usesThreshold {
                        Button { model.threshold = Double(otsu) } label: {
                            Label("Оцу · \(otsu)", systemImage: "arrow.down.circle")
                        }.buttonStyle(.plain).foregroundStyle(accent)
                            .help("Подставить порог с исходного превью в ручную бинаризацию")
                    } else {
                        Text("Оцу · \(otsu)").foregroundStyle(accent)
                    }
                    Spacer()
                    Text("255")
                }.font(.caption.monospacedDigit()).foregroundStyle(Graphite.label)
                    .padding(.top, 3).padding(.bottom, 6)
            }
        }.padding(.horizontal, 7).background(Graphite.canvas, in: RoundedRectangle(cornerRadius: 8))
            .sheet(item: $model.book) { item in BookPanel(model: model, spread: item) }
            .sheet(item: $model.review) { item in PageReviewPanel(model: model, review: item) }
            .disabled(!canAnalyze).opacity(canAnalyze ? 1 : 0.55).padding(.bottom, 4)
    }

    private var singleFilter: some View {
        VStack(alignment: .leading, spacing: 5) {
            Menu {
                filters("Профили", [.automatic, .smart, .color, .restore])
                filters("Бумага", [.dust, .bleed])
                filters("Яркость", [.gray, .contrast, .clean, .invert])
                filters("Бинаризация", [.binary, .otsu, .sauvola])
                filters("Детали", [.median, .gaussian, .sharpen, .sobel])
                filters("Штрихи", [.thicken, .thin])
            } label: {
                Label(model.filter.rawValue, systemImage: model.filter.icon)
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
                .foregroundStyle(accent).padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(Graphite.selected, in: RoundedRectangle(cornerRadius: 6))
                .help(model.filter.hint)
            if !compact || brightness == nil {
                Text(model.filter.hint).font(.caption).foregroundStyle(Graphite.label)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }
        }
    }

    private func filters(_ title: String, _ modes: [Filter]) -> some View {
        Section(title) {
            ForEach(modes, id: \.self) { mode in
                Button { model.filter = mode } label: {
                    Label(mode.rawValue, systemImage: model.filter == mode ? "checkmark" : mode.icon)
                }
            }
        }
    }

    private var chainControls: some View {
        VStack(spacing: 3) {
            HStack {
                Text("Шаги · \(model.chain.count) из \(FilterStep.maxCount)").font(.caption).foregroundStyle(Graphite.label)
                Spacer()
                Menu {
                    Button("Документ") { model.setChain([.median, .clean, .binary]) }
                    Button("Полутона") { model.setChain([.median, .clean]) }
                    Button("Текст без сглаживания") { model.setChain([.clean, .binary]) }
                    Divider()
                    Button("Текст в тени") { model.setChain([.median, .sauvola]) }
                    Button("Чёткие линии") { model.setChain([.contrast, .sharpen, .otsu]) }
                    Button("Тонкие штрихи") { model.setChain([.otsu, .thicken]) }
                } label: { Text("Наборы").font(.callout) }
                    .menuStyle(.borderlessButton).fixedSize()
            }.padding(.horizontal, 5).padding(.bottom, 3)
            ForEach(model.chain, id: \.self) { step in
                StepRow(model: model, step: step)
            }
            if model.chain.count < FilterStep.maxCount {
                Menu {
                    ForEach(FilterStep.allCases.filter { !model.chain.contains($0) }, id: \.self) { step in
                        Button { model.toggleStep(step) } label: {
                            Label(step.filter.rawValue, systemImage: step.filter.icon)
                        }
                    }
                } label: {
                    Label("Добавить шаг", systemImage: "plus").foregroundStyle(Graphite.label)
                }.menuStyle(.borderlessButton).fixedSize().frame(height: 28)
            }
        }
    }
}

private struct BrightnessChart: View {
    let bins: [Int]
    let otsu: Int

    var body: some View {
        Canvas { context, size in
            guard let peak = bins.max(), peak > 0 else { return }
            let dx = size.width / CGFloat(bins.count)
            // Логарифмическая шкала сохраняет видимость штрихов на белой бумаге.
            let scale = size.height / log1p(CGFloat(peak))
            var bars = Path()
            for (i, count) in bins.enumerated() where count > 0 {
                let h = scale * log1p(CGFloat(count))
                bars.addRect(CGRect(x: CGFloat(i) * dx, y: size.height - h, width: dx, height: h))
            }
            context.fill(bars, with: .color(Graphite.cyan.opacity(0.75)))
            let marker = CGRect(x: CGFloat(otsu) * dx, y: 0, width: 1, height: size.height)
            context.fill(Path(marker), with: .color(accent))
        }.background(Graphite.base)
            .accessibilityLabel("Гистограмма яркости превью, порог Оцу \(otsu)")
            .help("Распределение яркости на превью до фильтров. Шкала частот логарифмическая. Жёлтая линия показывает порог Оцу.")
    }
}

private struct StepRow: View {
    @ObservedObject var model: Workspace
    let step: FilterStep
    @State private var targeted = false
    private var position: Int? { model.chain.firstIndex(of: step) }

    var body: some View {
        if let i = position {
            HStack(spacing: 6) {
                Text("\(i + 1)").font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Graphite.cyan).frame(width: 17)
                Button { withAnimation { model.toggleStep(step) } } label: {
                    Text(step.filter.rawValue).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }.disabled(model.chain.count == 1)
                    .help(model.chain.count == 1 ? "Оставь хотя бы один шаг" : "Убрать из цепочки")
                arrow(i, -1)
                arrow(i, 1)
                Button { withAnimation { model.toggleStep(step) } } label: {
                    Image(systemName: "minus.circle").foregroundStyle(Graphite.label).frame(width: 18, height: 24)
                }.disabled(model.chain.count == 1).help("Убрать шаг")
            }.buttonStyle(.plain).padding(.horizontal, 8).frame(height: 31)
            .foregroundStyle(accent)
            .background(Graphite.selected, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(targeted ? Graphite.cyan : .clear))
            .draggable("scanline-step-\(step.rawValue)")
            .dropDestination(for: String.self) { items, _ in
                guard let from = model.chain.first(where: { "scanline-step-\($0.rawValue)" == items.first }) else { return false }
                withAnimation { model.moveStep(from, to: step) }
                return true
            } isTargeted: { targeted = $0 }
        }
    }

    private func arrow(_ i: Int, _ delta: Int) -> some View {
        Button {
            guard model.chain.indices.contains(i+delta) else { return }
            withAnimation { model.moveStep(step, to: model.chain[i+delta]) }
        } label: {
            Image(systemName: delta < 0 ? "chevron.up" : "chevron.down")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Graphite.label).frame(width: 16, height: 24)
        }.disabled(!model.chain.indices.contains(i+delta)).help(delta < 0 ? "Выше" : "Ниже")
    }
}
