import SwiftUI

struct StudioCommands: Commands {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner

    var body: some Commands {
        CommandMenu("Инструменты") {
            ForEach(StudioAction.customizable,id: \.self) { action in
                Button(action.rawValue) {
                    guard NSApp.modalWindow == nil, NSApp.mainWindow?.attachedSheet == nil else { return }
                    model.perform(action)
                }.keyboardShortcut(KeyEquivalent(Character(model.layout.key(for: action)!.lowercased())),
                                    modifiers: [.control,.command])
                    .disabled(scanner.active || scanner.switching || !model.canRun(action) || model.showPalette)
            }
        }
    }
}

struct Palette: View {
    @ObservedObject var model: Workspace
    @Binding var pending: StudioAction?
    @State private var text = ""
    @State private var selection = 0
    @FocusState private var focused: Bool
    private var commands: [StudioAction] { StudioAction.matches(text).filter(model.canRun) }

    private func pick(_ index: Int) {
        guard commands.indices.contains(index) else { return }
        pending = commands[index]
        model.showPalette = false
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "chevron.right").foregroundStyle(Graphite.cyan)
                TextField("Найти команду",text: $text).textFieldStyle(.plain)
                    .focused($focused).onSubmit { pick(selection) }
                    .onChange(of: text) { selection = 0 }
                    .onKeyPress(.downArrow) {
                        selection = (selection+1)%max(1,commands.count)
                        return .handled
                    }.onKeyPress(.upArrow) {
                        selection = (selection+max(1,commands.count)-1)%max(1,commands.count)
                        return .handled
                    }
                Button { model.showPalette = false } label: { Image(systemName: "xmark") }
                    .keyboardShortcut(.cancelAction).buttonStyle(.plain)
            }.padding(12).graphitePanel()
            VStack(spacing: 2) {
                if commands.isEmpty { Text("Нет доступных команд").foregroundStyle(Graphite.label).padding() }
                ForEach(Array(commands.enumerated()), id: \.element) { i,item in
                    Button { pick(i) } label: {
                        HStack {
                            Text(item.rawValue)
                            Spacer()
                            if let key = model.layout.key(for: item) { Text("⌃⌘"+key).foregroundStyle(Graphite.label) }
                        }.padding(.horizontal,10).frame(height: 32)
                            .foregroundStyle(selection == i ? accent : .white)
                            .background(selection == i ? Graphite.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(6).graphitePanel()
        }.padding(10).frame(width: 434).background(Graphite.base).preferredColorScheme(.dark)
            .onAppear { focused = true }
    }
}

struct PanelGrip: View {
    let vertical: Bool
    let size: CGFloat
    let maximum: CGFloat
    @Binding var value: Double
    @State private var hover = false

    var body: some View {
        GripView(vertical: vertical, size: size, maximum: maximum, value: $value)
            .frame(width: vertical ? 6 : nil,height: vertical ? nil : 6)
            .background(hover ? Graphite.cyan.opacity(0.65) : .clear, in: RoundedRectangle(cornerRadius: 2))
            .onHover { hover = $0 }
            .help("Перетащи границу. Двойной щелчок вернёт исходный размер.")
    }
}

private struct GripView: NSViewRepresentable {
    let vertical: Bool
    let size: CGFloat
    let maximum: CGFloat
    @Binding var value: Double

    final class Handle: NSView {
        var config: GripView?
        private var origin: CGFloat?
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: config?.vertical == true ? .resizeLeftRight : .resizeUpDown)
        }
        override func mouseDown(with event: NSEvent) {
            guard let config else { return }
            if event.clickCount == 2 {
                config.value = config.vertical ? 276 : 194
                origin = nil
            } else {
                let p = event.locationInWindow
                origin = config.size - (config.vertical ? p.x : p.y)
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let config, let origin else { return }
            let p = event.locationInWindow
            config.value = min(config.maximum,max(config.vertical ? 276 : 152,origin + (config.vertical ? p.x : p.y)))
        }
        override func mouseUp(with event: NSEvent) { origin = nil }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.config = self }
}

struct ImageRulers: View {
    let frame: Frame
    var body: some View {
        Canvas { ctx, size in
            for horizontal in [true,false] {
                let pixels = horizontal ? frame.w : frame.h
                let length = horizontal ? size.width-30 : size.height-20
                let step = max(1,Int(ceil(Double(pixels)*60/max(1,length))))
                let factor = pow(10.0, floor(log10(Double(step))))
                let interval = Int(ceil(Double(step)/factor)*factor)
                for n in stride(from: 0, to: pixels, by: max(1,interval)) {
                    let p = CGFloat(n)*length/CGFloat(pixels)+(horizontal ? 30 : 20)
                    let tick = horizontal ? CGRect(x:p,y:14,width:1,height:5) : CGRect(x:23,y:p,width:5,height:1)
                    ctx.fill(Path(tick), with: .color(Graphite.cyan))
                    let point = horizontal ? CGPoint(x:p+2,y:7) : CGPoint(x:22,y:p+6)
                    ctx.draw(Text(verbatim:String(n)).font(.system(size:9,design:.monospaced))
                        .foregroundColor(Graphite.label), at:point, anchor:horizontal ? .leading : .trailing)
                }
            }
        }.allowsHitTesting(false)
    }
}
