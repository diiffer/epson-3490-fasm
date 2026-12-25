import SwiftUI

struct FilterPanel: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                modeButton("Фильтр", chain: false)
                modeButton("Цепочка", chain: true)
            }.padding(3).background(Graphite.base, in: RoundedRectangle(cornerRadius: 8))
                .padding(.bottom, 4)
            if model.chainMode {
                chainControls
            } else {
                singleFilters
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

    private var singleFilters: some View {
        VStack(spacing: 0) {
            ForEach(Filter.allCases, id: \.self) { mode in
                Button { model.filter = mode } label: {
                    HStack {
                        Image(systemName: mode.icon).frame(width: 18)
                        Text(mode.rawValue)
                        Spacer()
                        if model.filter == mode { Image(systemName: "checkmark").font(.caption) }
                    }.padding(.horizontal, 9).frame(height: 33)
                    .foregroundStyle(model.filter == mode ? accent : Graphite.label)
                    .background(model.filter == mode ? Graphite.selected : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }.buttonStyle(.plain).help(mode.hint)
            }
        }
    }

    private var chainControls: some View {
        VStack(spacing: 3) {
            HStack {
                Text("Порядок шагов").font(.caption).foregroundStyle(Graphite.label)
                Spacer()
                Menu {
                    Button("Документ") { model.setChain([.median, .clean, .binary]) }
                    Button("Полутона") { model.setChain([.median, .clean]) }
                    Button("Текст без сглаживания") { model.setChain([.clean, .binary]) }
                } label: { Text("Наборы").font(.callout) }
                    .menuStyle(.borderlessButton).fixedSize()
            }.padding(.horizontal, 5).padding(.bottom, 3)
            ForEach(model.chain + FilterStep.allCases.filter { !model.chain.contains($0) }, id: \.self) { step in
                StepRow(model: model, step: step)
            }
        }
    }
}

private struct StepRow: View {
    @ObservedObject var model: Workspace
    let step: FilterStep
    @State private var targeted = false
    private var position: Int? { model.chain.firstIndex(of: step) }

    var body: some View {
        HStack(spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.15)) { model.toggleStep(step) } } label: {
                HStack(spacing: 8) {
                    if let position {
                        Text("\(position + 1)").font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Graphite.cyan).frame(width: 17)
                    } else { Image(systemName: "plus").frame(width: 17) }
                    Text(step.filter.rawValue)
                    Spacer()
                }.frame(height: 31).contentShape(Rectangle())
            }
            .disabled(position != nil && model.chain.count == 1)
            .help(position == nil ? "Добавить в конец" : model.chain.count == 1 ? "Оставь хотя бы один шаг" : "Убрать из цепочки")
            if let i = position {
                arrow(i, -1)
                arrow(i, 1)
                Button { model.toggleStep(step) } label: {
                    Image(systemName: "minus.circle").foregroundStyle(Graphite.label).frame(width: 18, height: 24)
                }.disabled(model.chain.count == 1).help("Убрать шаг")
            }
        }.buttonStyle(.plain).padding(.horizontal, 8)
        .foregroundStyle(position == nil ? Graphite.label : accent)
        .background(position == nil ? .clear : Graphite.selected, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(targeted ? Graphite.cyan : .clear))
        .draggable("scanline-step-\(step.rawValue)")
        .dropDestination(for: String.self) { items, _ in
            guard let from = model.chain.first(where: { "scanline-step-\($0.rawValue)" == items.first }),
                  position != nil else { return false }
            withAnimation { model.moveStep(from, to: step) }
            return true
        } isTargeted: { targeted = $0 && position != nil }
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
