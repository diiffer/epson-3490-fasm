import SwiftUI

let accent = Color(red: 0.06, green: 0.46, blue: 0.40)
let mintInk = Color(red: 0.44, green: 0.90, blue: 0.76)

struct EmptyCanvas: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.22))
                    .frame(width: 174, height: 128).offset(y: 36)
                RoundedRectangle(cornerRadius: 16).fill(
                    LinearGradient(colors: [Color(white: 0.40), Color(white: 0.23)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 174, height: 120).offset(y: 30)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.25)).offset(y: 30))
                RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.12)).frame(width: 154, height: 91).offset(y: 26)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        Circle().fill(accent).frame(width: 14, height: 14)
                        Capsule().fill(.black.opacity(0.68)).frame(width: 42, height: 5)
                    }
                    ForEach([70,56,66,54,38], id: \.self) { length in
                        Capsule().fill(.black.opacity(0.20)).frame(width: CGFloat(length), height: 3)
                    }
                    Spacer()
                }
                .padding(15).frame(width: 105, height: 142)
                .background(.linearGradient(colors: [.white, Color(white: 0.81)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .rotationEffect(.degrees(-8)).offset(y: -15)
                Rectangle().fill(mintInk.opacity(0.22)).frame(width: 154, height: 37).offset(y: 5)
                Capsule().fill(mintInk).frame(width: 185, height: 3).shadow(color: mintInk, radius: 7).offset(y: 24)
                Circle().fill(mintInk).frame(width: 5).offset(x: 66, y: 81)
            }.frame(width: 220, height: 212)
            Text("Новый скан").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
            Text("Запусти сканирование или перетащи сюда изображение")
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.72)).padding(.top, 9)
            Button(action: model.open) {
                Label("Открыть файл", systemImage: "folder").font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.white.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.22)))
            }.buttonStyle(.plain).foregroundStyle(.white).padding(.top, 24)
            Text("TIFF   ·   JPEG   ·   PNG   ·   HEIC").font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.52)).padding(.top, 19)
        }
    }
}

struct PreviewCanvas: View {
    @ObservedObject var model: Workspace
    @ObservedObject var scanner: Scanner
    @State private var initialZoom: CGFloat?
    @State private var fraction = 0.5
    @State private var dragging = false

    var body: some View {
        ZStack {
            Color(red: 0.125, green: 0.145, blue: 0.16)
            Canvas { ctx, size in
                for x in stride(from: 12.0, to: size.width, by: 22) {
                    for y in stride(from: 12.0, to: size.height, by: 22) {
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.white.opacity(0.125)))
                    }
                }
            }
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
                                    .mask(alignment: .trailing) { Rectangle().frame(width: w*(1-fraction)) }
                                Rectangle().fill(mintInk).frame(width: 2, height: h).offset(x: w*fraction-1)
                                Image(systemName: "arrow.left.and.right").foregroundStyle(.black)
                                    .padding(8).background(mintInk, in: Circle()).position(x: w*fraction, y: h/2)
                                Color.clear.frame(width: w, height: h).contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                                        fraction = min(1, max(0, $0.location.x/w))
                                    })
                            }
                        }.frame(width: w, height: h).shadow(color: .black.opacity(0.32), radius: 10)
                        .padding(30).frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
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
            if dragging { RoundedRectangle(cornerRadius: 12).stroke(mintInk, lineWidth: 3).padding(10) }
        }
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            guard model.visible != nil else { return }
            if initialZoom == nil { initialZoom = model.zoom }
            model.zoom = min(6, max(1, (initialZoom ?? 1) * value.magnification))
        }.onEnded { _ in initialZoom = nil })
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL, model.task == nil, !scanner.active else { return false }
            model.load(url)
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
            Rectangle().stroke(mintInk, lineWidth: 2).frame(width: box.width, height: box.height)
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
