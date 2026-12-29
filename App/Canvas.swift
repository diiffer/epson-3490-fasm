import SwiftUI

struct EmptyCanvas: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Image(systemName: "viewfinder").font(.system(size: 56, weight: .ultraLight))
                    .foregroundStyle(Graphite.label)
                Image(systemName: "doc.text").font(.system(size: 24, weight: .light))
                    .foregroundStyle(.white.opacity(0.85))
                Capsule().fill(accent).frame(width: 50, height: 1.5).offset(y: 5)
            }.padding(.bottom, 6)
            Text("Отсканируй лист или перетащи файл сюда")
                .font(.system(size: 14)).foregroundStyle(Graphite.label)
            Button(action: model.open) {
                HStack(spacing: 12) {
                    Text("Открыть файл")
                    Text("⌘O").foregroundStyle(Graphite.label)
                }
            }.buttonStyle(PanelButton(primary: true))
        }
    }
}

struct PreviewCanvas: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var initialZoom: CGFloat?
    @State private var dragging = false
    @State private var sample: PixelSample?

    var body: some View {
        ZStack {
            Graphite.canvas
            if let frame = model.visible {
                GeometryReader { geo in
                    let fit = min((geo.size.width-60)/CGFloat(frame.w), (geo.size.height-60)/CGFloat(frame.h))
                    let w = CGFloat(frame.w)*fit*model.zoom
                    let h = CGFloat(frame.h)*fit*model.zoom
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            Image(decorative: frame.image, scale: 1).resizable().frame(width: w, height: h)
                            if model.showingBed || model.cropping {
                                selection(w, h)
                            } else if model.display == .compare, let result = model.output {
                                Image(decorative: result.image, scale: 1).resizable().frame(width: w, height: h)
                                    .mask(alignment: .trailing) { Rectangle().frame(width: w*(1-model.fraction)) }
                                Rectangle().fill(accent).frame(width: 2, height: h).offset(x: w*model.fraction-1)
                                Image(systemName: "arrow.left.and.right").foregroundStyle(.black)
                                    .padding(8).background(accent, in: Circle()).position(x: w*model.fraction, y: h/2)
                                Color.clear.frame(width: w, height: h).contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                                        model.fraction = min(1, max(0, $0.location.x/w))
                                    })
                            }
                        }.frame(width: w, height: h).shadow(color: .black.opacity(0.32), radius: 10)
                        .overlay(alignment: .topLeading) {
                            if model.layout.rulers {
                                ImageRulers(frame: frame).frame(width: w+30, height: h+20)
                                    .offset(x: -30,y: -20).allowsHitTesting(false)
                            }
                        }
                        .onContinuousHover { phase in
                            guard model.layout.rulers, case .active(let point) = phase else { sample = nil; return }
                            let after = model.display == .compare && !model.showingBed && !model.cropping && point.x >= w*model.fraction
                            sample = PixelSample.read(after ? model.output ?? frame : frame,
                                                      point: point, size: CGSize(width: w,height: h))
                        }
                        .padding(30).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }.id(model.showingBed ? nil : model.activeID)
                }
            } else { EmptyCanvas(model: model) }
            if model.display == .compare && !model.showingBed && model.output != nil {
                VStack {
                    HStack {
                        Text("До")
                        Spacer()
                        Text("После")
                    }.font(.caption.bold()).foregroundStyle(.white)
                     .padding(.horizontal, 18).padding(.top, 8)
                    Spacer()
                }.allowsHitTesting(false)
            }
            if model.layout.rulers, model.visible != nil, let sample {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(red: Double(sample.r)/255, green: Double(sample.g)/255, blue: Double(sample.b)/255))
                            .frame(width: 13,height: 13).overlay(RoundedRectangle(cornerRadius: 3).stroke(Graphite.label))
                        Text(verbatim: "x \(sample.x)  y \(sample.y)   \(sample.hex)")
                            .font(.system(size: 12,design: .monospaced))
                    }.padding(7).background(Graphite.base,in: RoundedRectangle(cornerRadius: 7))
                }.padding(.bottom,8).allowsHitTesting(false)
            }
            if dragging { RoundedRectangle(cornerRadius: 12).stroke(accent, lineWidth: 3).padding(10) }
        }
        .onChange(of: model.activeID) { sample = nil }
        .onChange(of: model.layout.rulers) { sample = nil }
        .onChange(of: model.display) { sample = nil }
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            guard model.visible != nil else { return }
            if initialZoom == nil { initialZoom = model.zoom }
            model.zoom = min(6, max(1, (initialZoom ?? 1) * value.magnification))
        }.onEnded { _ in initialZoom = nil })
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL), model.task == nil,
                  !scanner.active, !scanner.switching, !model.cropping else { return false }
            model.load(urls)
            return true
        } isTargeted: { dragging = $0 }
    }

    private func selection(_ w: CGFloat, _ h: CGFloat) -> some View {
        let bed = model.cropping ? CGSize(width: 1, height: 1) : scanner.bed
        let box = (model.cropping ? model.cropRect : model.paper.rect(bed: bed, selection: model.selection))
            .intersection(CGRect(origin: .zero, size: bed))
            .applying(CGAffineTransform(scaleX: w/bed.width, y: h/bed.height))
        return ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(x: 0, y: 0, width: w, height: h)); p.addRect(box) }
                .fill(.black.opacity(0.48), style: FillStyle(eoFill: true))
            Path { p in
                for f in [CGFloat(1)/3, CGFloat(2)/3] {
                    p.move(to: CGPoint(x: box.minX + box.width*f, y: box.minY))
                    p.addLine(to: CGPoint(x: box.minX + box.width*f, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: box.minY + box.height*f))
                    p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height*f))
                }
            }.stroke(.white.opacity(0.55), lineWidth: 1)
            Rectangle().stroke(accent, lineWidth: 2).frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
        }
        .frame(width: w, height: h).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3).onChanged { d in
            let rect = CGRect(x: d.startLocation.x, y: d.startLocation.y,
                              width: d.translation.width, height: d.translation.height)
                .standardized.intersection(CGRect(x: 0, y: 0, width: w, height: h))
            if rect.width >= 4 && rect.height >= 4 {
                let area = rect.applying(CGAffineTransform(scaleX: 1/w, y: 1/h))
                if model.cropping { model.cropRect = area }
                else { model.selection = area; model.paper = .custom }
            }
        })
    }
}
