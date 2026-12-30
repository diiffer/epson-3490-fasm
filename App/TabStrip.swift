import SwiftUI

extension Workspace {
    @MainActor func requestClose(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        if tab.dirty {
            let alert = NSAlert()
            alert.messageText = "Закрыть «\(tab.title)»?"
            alert.informativeText = "Несохранённые правки будут потеряны. Исходный файл и страницы PDF останутся."
            alert.addButton(withTitle: "Отмена")
            alert.addButton(withTitle: "Закрыть").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        closeFile(id)
    }

    @MainActor func requestRename(_ tab: ScanTab) {
        let alert = NSAlert()
        alert.messageText = "Переименовать файл на диске?"
        alert.informativeText = "Расширение файла и папка останутся прежними."
        let field = NSTextField(string: tab.url.deletingPathExtension().lastPathComponent)
        field.frame.size = NSSize(width: 300, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Переименовать")
        alert.addButton(withTitle: "Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try rename(tab.id, stem: field.stringValue) }
        catch { report(error) }
    }
}

struct TabStrip: View {
    @ObservedObject var model: Workspace

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    if model.tabs.isEmpty || model.showingBed {
                        Label(model.showingBed ? "Обзор" : "Рабочая область",
                              systemImage: model.showingBed ? "viewfinder" : "doc")
                            .padding(.horizontal, 12).tabSurface(active: true, hover: false)
                            .id("placeholder")
                    }
                    ForEach(model.tabs) { tab in
                        DocumentTab(model: model, tab: tab).id(tab.id)
                    }
                }
            }
            .onChange(of: model.activeID) { _, value in
                if let value { reader.scrollTo(value) }
            }
            .onChange(of: model.showingBed) { _, overview in
                if overview { reader.scrollTo("placeholder") }
                else if let id = model.activeID { reader.scrollTo(id) }
            }
        }.frame(height: 36).padding(.top, 6)
    }
}

private extension View {
    func tabSurface(active: Bool, hover: Bool) -> some View {
        frame(height: 36)
            .foregroundStyle(active ? accent : Graphite.label)
            .background(active ? Graphite.selected : hover ? Graphite.canvas : Color.clear,
                        in: UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
            .overlay(alignment: .bottom) {
                Rectangle().fill(active ? accent : Color.clear).frame(height: 1)
            }
    }
}

private struct DocumentTab: View {
    @ObservedObject var model: Workspace
    let tab: ScanTab
    @State private var hovering = false
    @State private var closeHover = false
    @State private var target = false
    private var active: Bool { model.activeID == tab.id && !model.showingBed }

    var body: some View {
        HStack(spacing: 4) {
            Button { model.select(tab.id) } label: {
                HStack(spacing: 7) {
                    Image(systemName: tab.source == nil ? "arrow.down.circle" : "photo").foregroundStyle(active ? Graphite.cyan : Graphite.label)
                    Text(tab.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 143)
                }.padding(.leading, 11).frame(height: 36).contentShape(Rectangle())
            }.help(tab.source == nil ? "Снимок загрузится при выборе вкладки" : tab.url.path)
            Button { model.requestClose(tab.id) } label: {
                Image(systemName: tab.dirty && !hovering ? "circle.fill" : "xmark")
                    .font(.system(size: tab.dirty && !hovering ? 7 : 10, weight: .semibold))
                    .foregroundStyle(closeHover ? Color.white : tab.dirty ? accent : Graphite.label)
                    .frame(width: 20, height: 20)
                    .background(.white.opacity(closeHover ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
            }.onHover { closeHover = $0 }.padding(.trailing, 6)
                .help("Закрыть вкладку (⌘W)").accessibilityLabel("Закрыть \(tab.title)")
        }
        .tabSurface(active: active, hover: hovering)
        .onHover { hovering = $0 }
        .overlay(alignment: .leading) { if target { Rectangle().fill(accent).frame(width: 2) } }
        .contextMenu {
            Button("Переименовать файл…") { model.requestRename(tab) }
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([tab.url]) }
            Divider()
            Button("Освободить кэш вкладок") { model.releaseMemory() }
                .disabled(model.task != nil || !model.tabs.contains { $0.id != model.activeID && $0.canUnload })
            Button("Закрыть вкладку") { model.requestClose(tab.id) }
        }
        .draggable(tab.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, let id = UUID(uuidString: item),
                  model.tabs.contains(where: { $0.id == id }) else { return false }
            withAnimation(.easeOut(duration: 0.15)) { model.move(id, to: tab.id) }
            return true
        } isTargeted: { target = $0 }
    }
}

// Перехватываем закрытие вкладки только в основном окне, не в настройках или диалогах.
struct TabKeys: NSViewRepresentable {
    let model: Workspace
    let scanner: Scanner

    final class KeyView: NSView {
        var monitor: Any?
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard let window = view?.window, window.isKeyWindow, NSApp.modalWindow == nil,
                  window.attachedSheet == nil, !model.tabs.isEmpty || model.showPages else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let close = flags == .command && (event.charactersIgnoringModifiers == "w" || event.charactersIgnoringModifiers == "ц")
            let cycle = event.keyCode == 48 && (flags == .control || flags == [.control, .shift])
            guard close || cycle else { return event }
            guard !scanner.active, !scanner.switching, model.task == nil, !model.cropping else { return nil }
            if model.showPages {
                if !event.isARepeat { model.showPages = false }
                return nil
            }
            if close, let id = model.activeID {
                if model.showingBed { model.select(id) }
                else if !event.isARepeat { model.requestClose(id) }
            } else { model.cycle(flags.contains(.shift) ? -1 : 1) }
            return nil
        }
        return view
    }

    func updateNSView(_ nsView: KeyView, context: Context) {}
}
