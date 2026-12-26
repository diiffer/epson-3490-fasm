import Foundation
import ImageCaptureCore

final class Check: NSObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate {
    let browser = ICDeviceBrowser()
    var scanner: ICScannerDevice?
    var result: Int32 = 1
    var started = false
    var saved = false
    let mode = CommandLine.arguments.last!

    func start() {
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue:
            ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        browser.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            if self.scanner == nil { print("Epson не найден через ImageCaptureCore"); exit(1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
            print("Истекло время ожидания")
            self.scanner?.cancelScan()
            self.finish(false)
        }
    }

    func finish(_ ok: Bool) {
        result = ok ? 0 : 1
        scanner?.requestCloseSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { exit(1) }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard scanner == nil, let s = device as? ICScannerDevice else { return }
        print(s.name ?? "Scanner", s.usbVendorID, s.usbProductID)
        guard s.usbVendorID == 0x04b8, s.usbProductID == 0x0122 else { return }
        scanner = s
        s.delegate = self
        s.requestOpenSession()
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        if device === scanner { exit(1) }
    }
    func didRemove(_ device: ICDevice) { exit(1) }
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error { print(error); exit(1) }
        print("Сессия открыта")
    }
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        if let error { print(error); exit(1) }
        exit(result)
    }
    func deviceDidBecomeReady(_ device: ICDevice) {
        guard let s = scanner, !started else { return }
        started = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.run(s) }
    }
    func device(_ device: ICDevice, didEncounterError error: Error?) {
        if let error { print(error); finish(false) }
    }
    func run(_ s: ICScannerDevice) {
        let u = s.selectedFunctionalUnit
        print("Источники", s.availableFunctionalUnitTypes, "Выбран", u.type.rawValue)
        print("dpi", u.preferredResolutions as NSIndexSet, "Глубина", u.supportedBitDepths as NSIndexSet)
        guard u.type == .flatbed else { print("Нужен планшет"); finish(false); return }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            print("Статус", u.state.rawValue, u.scanProgressPercentDone, "%")
        }
        if mode == "preview" {
            guard u.canPerformOverviewScan else { finish(false); return }
            u.overviewResolution = 72
            s.requestOverviewScan()
            return
        }
        guard mode == "scan" || mode == "a4" else { finish(true); return }
        u.measurementUnit = .inches
        u.pixelDataType = .RGB
        guard u.supportedResolutions.contains(300), u.supportedBitDepths.contains(8) else {
            print("Режим 300 dpi / 8 бит недоступен"); finish(false); return
        }
        u.bitDepth = .depth8Bits
        u.resolution = 300
        let size = mode == "a4"
            ? CGSize(width: 210.0 / 25.4, height: 297.0 / 25.4)
            : CGSize(width: 3, height: 3)
        u.scanArea = CGRect(origin: .zero, size: size)
        s.transferMode = .fileBased
        s.downloadsDirectory = URL(fileURLWithPath: "scans", isDirectory: true)
        s.documentName = (mode == "a4" ? "a4-" : "test-") + UUID().uuidString
        s.documentUTI = "public.tiff"
        print("Область", u.scanArea, u.resolution, "dpi")
        s.requestScan()
    }
    func scannerDevice(_ scanner: ICScannerDevice, didCompleteOverviewScanWithError error: Error?) {
        if let error { print(error) }
        let image = scanner.selectedFunctionalUnit.overviewImage
        print("Обзор", image?.width ?? 0, image?.height ?? 0)
        finish(error == nil && image != nil)
    }
    func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        print(url.path)
        saved = true
    }
    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: Error?) {
        if let error { print(error) }
        finish(error == nil && saved)
    }
}
setbuf(stdout, nil)
if ["scan", "a4"].contains(CommandLine.arguments.last!) {
    try FileManager.default.createDirectory(atPath: "scans", withIntermediateDirectories: true)
}
let check = Check()
check.start()
RunLoop.main.run()
