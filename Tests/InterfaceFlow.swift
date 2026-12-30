import AppKit

@main
struct InterfaceFlow {
    @MainActor static func main() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let model = Workspace(defaults: defaults,offline: true)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        precondition(StudioAction.matches("лист") == [.review])
        precondition(StudioAction.matches("РАЗд разв") == [.book])
        precondition(!model.canRun(.book))
        model.layout.sidebar = 412
        model.layout.queue = 410
        precondition(model.layout.width(968) == 298 && model.layout.height(658) == 268)
        precondition(model.layout.width(1810) == 412 && model.layout.height(1120) == 410)
        model.layout.assign("B",to: .palette)
        precondition(model.layout.key(for:.palette) == "B" && model.layout.key(for:.book) == "K")
        model.layout.assign("F",to: .palette)
        precondition(model.layout.key(for:.palette) == "B")
        model.perform(.ruler)
        let loaded = StudioOptions.read(defaults)
        precondition(loaded.rulers && loaded.sidebar == 412 && Set(loaded.shortcuts).count == 4)
        model.perform(.reset)
        precondition(model.layout.queue == 194 && model.layout.sidebar == 276)
        model.perform(.palette)
        precondition(model.showPalette)
        let pixels = Data([255,0,0, 0,255,0, 0,0,255, 18,52,86])
        let frame = try Frame.fromRGB(pixels,width: 2,height: 2,dpi: 72)
        for side in [2,80,540] {
            let size = CGSize(width:side,height:side)
            let sample = PixelSample.read(frame,point: CGPoint(x:side-1,y:side-1),size:size)
            precondition(sample?.hex == "#123456" && sample?.x == 1 && sample?.y == 1)
            precondition(PixelSample.read(frame,point: CGPoint(x:0,y:0),size:size)?.hex == "#FF0000")
            precondition(PixelSample.read(frame,point: CGPoint(x:side,y:0),size:size) == nil)
        }
        let gray = try frame.grayscale(Data([0,225,129,255]))
        let value = PixelSample.read(gray,point: CGPoint(x:1,y:1),size: CGSize(width:2,height:2))
        precondition(value?.hex == "#FFFFFF")
        print("Layout limits, palette, key conflicts, persistence and pixel sampling across zoom levels OK")
    }
}
