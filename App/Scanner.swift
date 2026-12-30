import Foundation
import Combine
import ImageCaptureCore

enum EpsonButton: String, Identifiable, CaseIterable {
    case start = "Start"
    case pdf = "PDF"
    case copy = "Copy"
    case mail = "E-mail"

    var id: String { rawValue }

    init?(event: String) {
        switch event {
        case ICButtonTypeScan: self = .start
        case ICButtonTypeWeb: self = .pdf
        case ICButtonTypeCopy: self = .copy
        case ICButtonTypeMail: self = .mail
        default: return nil
        }
    }

    var action: String {
        switch self {
        case .start: return "Сканировать"
        case .pdf: return "Сканировать и добавить в PDF"
        case .copy: return "Сканировать и открыть окно печати"
        case .mail: return "Сканировать и создать черновик письма"
        }
    }
}

enum Capture {
    case overview(Frame)
    case file(URL)
}

final class Scanner: NSObject, ObservableObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate {
    enum Panel { case off, opening, ready, closing }
    @Published private(set) var panel = Panel.off
    @Published var panelError: String?
    let presses = PassthroughSubject<EpsonButton, Never>()
    private var panelTimer: Timer?
    private var restoreRetries = 0
    private var lastPress = Date.distantPast

    var switching: Bool { panel == .opening || panel == .closing }

    func listen(_ enabled: Bool) {
        guard let s = device, connected, !active, !switching, enabled != (panel == .ready) else { return }
        restoreRetries = enabled && resumeButtons ? 2 : 0
        resumeButtons = false
        panel = enabled ? .opening : .closing
        panelTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.stopListening("Epson не подтвердил переключение кнопок")
            if let d = self.device, d.hasOpenSession { self.closeSession(d) }
        }
        if enabled { openSession(s) }
        else { closeSession(s) }
    }

    private func stopListening(_ reason: String? = nil) {
        panelTimer?.invalidate()
        panelTimer = nil
        restoreRetries = 0
        panel = .off
        panelError = reason
    }

    // Драйвер 3490 передаёт PDF как Web через этот Objective-C селектор.
    @objc(device:didReceiveButtonPress:)
    func device(_ d: ICDevice, pressed event: NSString) {
        guard d === device, panel == .ready, !active,
              let button = EpsonButton(event: event as String),
              Date().timeIntervalSince(lastPress) > 0.6 else { return }
        lastPress = Date()
        presses.send(button)
    }

    private let browser = ICDeviceBrowser()
    // Обозреватель может вернуть тот же объект после сна. Запросы живут
    // до ответа драйвера, независимо от того, выбран ли ещё этот сканер.
    private let openingSessions = NSHashTable<ICDevice>(options: [.weakMemory, .objectPointerPersonality])
    private let closingSessions = NSHashTable<ICDevice>(options: [.weakMemory, .objectPointerPersonality])

    private func openSession(_ d: ICDevice) {
        guard !openingSessions.contains(d), !closingSessions.contains(d) else { return }
        openingSessions.add(d)
        d.requestOpenSession()
    }

    private func closeSession(_ d: ICDevice) {
        guard !closingSessions.contains(d), !openingSessions.contains(d) else { return }
        closingSessions.add(d)
        d.requestCloseSession()
    }

    private var sleeping = false
    private var resumeButtons = false
    private var activity: NSObjectProtocol?
    private var device: ICScannerDevice?
    private var timer: Timer?
    private var deadline = Date()
    private var began = false
    private var closing = false
    private var cancelled = false
    private var target: URL?
    private var file: URL?
    private var region: CGRect?
    private var resolution = 300
    private var depth = 8
    private var result: Result<Capture, Error>?
    private var completion: ((Result<Capture, Error>) -> Void)?
    @Published var connected = false
    @Published var active = false
    @Published var message = ""
    @Published var progress: Double = 0
    static let resolutions = [72, 150, 200, 300, 400, 600, 1200, 1600, 2400, 3200]
    @Published var dpi = Scanner.resolutions
    @Published var bed = CGSize(width: 8.5, height: 11.7)

    init(discover: Bool = true) {
        super.init()
        guard discover else { return }
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue:
            ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        browser.start()
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd d: ICDevice, moreComing: Bool) {
        guard !sleeping, browser === self.browser, device == nil, let s = d as? ICScannerDevice,
              d.usbVendorID == 0x04b8, d.usbProductID == 0x0122 else { return }
        attach(s)
    }

    func attach(_ s: ICScannerDevice) {
        guard !sleeping, device == nil else { return }
        device = s
        s.delegate = self
        restoreConnection(s)
    }

    private func restoreConnection(_ d: ICDevice) {
        guard d === device, !sleeping, !connected,
              !openingSessions.contains(d), !closingSessions.contains(d) else { return }
        connected = true
        if resumeButtons { listen(true) }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove d: ICDevice, moreGoing: Bool) {
        didRemove(d)
    }

    func didRemove(_ d: ICDevice) {
        guard d === device else { return }
        stopListening()
        connected = false
        device = nil
        if active { complete(.failure(Failure("Сканер отключён"))) }
    }

    // nil означает обзор. Остальные координаты заданы в дюймах.
    func capture(area: CGRect?, dpi: Int, folder: URL, bits: Int = 8,
                 completion: @escaping (Result<Capture, Error>) -> Void) {
        guard let s = device, connected, !active, !switching else {
            completion(.failure(Failure("Сканер отключён или занят")))
            return
        }
        region = area
        resolution = dpi
        depth = bits
        target = folder
        self.completion = completion
        began = false
        closing = false
        cancelled = false
        result = nil
        file = nil
        progress = 0
        message = "Подключение к Epson…"
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled,
                                                          reason: "Сканирование Epson")
        active = true
        deadline = Date().addingTimeInterval(30)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        if panel == .ready && s.hasOpenSession { deviceDidBecomeReady(s) }
        else { openSession(s) }
    }

    private func tick() {
        guard let s = device, active else { return }
        if Date() > deadline {
            if closing { complete(.failure(Failure("Epson не подтвердил закрытие сеанса"))) }
            else {
                if began { s.cancelScan() }
                finish(.failure(Failure("Epson не отвечает. Проверь питание и подключение.")))
            }
            return
        }
        if began && !closing {
            progress = min(1, max(0, Double(s.selectedFunctionalUnit.scanProgressPercentDone) / 100))
        }
    }

    func device(_ d: ICDevice, didOpenSessionWithError error: Error?) {
        guard openingSessions.contains(d) else { return }
        openingSessions.remove(d)
        // Сон или отключение могли прервать ещё не открытый сеанс.
        guard d === device, connected else {
            if error == nil { closeSession(d) }
            else { restoreConnection(d) }
            return
        }
        if !active {
            // Epson иногда отклоняет первое открытие даже после подтверждения
            // закрытия. Повторяем только завершившийся отказом запрос.
            if error != nil, panel == .opening, restoreRetries > 0, !d.hasOpenSession,
               let timer = panelTimer {
                restoreRetries -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak d] in
                    guard let self, let d, self.device === d, self.panelTimer === timer,
                          self.connected, self.panel == .opening else { return }
                    self.openSession(d)
                }
                return
            }
            if let error { stopListening(error.localizedDescription) }
            else if panel == .off { closeSession(d) }
            return
        }
        if let error {
            complete(.failure(Failure("Не удалось открыть Epson. Закрой другие программы сканирования. " + error.localizedDescription)))
        } else if cancelled { finish(.failure(CancellationError())) }
    }

    func deviceDidBecomeReady(_ d: ICDevice) {
        guard d === device, connected else { return }
        if panel == .opening {
            guard d.hasOpenSession else { return }
            restoreRetries = 0
            panelTimer?.invalidate()
            panelTimer = nil
            panel = .ready
            return
        }
        guard !began, active, !closing else { return }
        let current = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.timer === current, self.active, !self.closing, !self.began,
                  let s = self.device else { return }
            do { try self.begin(s) } catch { self.finish(.failure(error)) }
        }
    }

    private func begin(_ s: ICScannerDevice) throws {
        if cancelled { throw CancellationError() }
        let u = s.selectedFunctionalUnit
        guard u.type == .flatbed else { throw Failure("Выбери планшетный режим Epson") }
        u.measurementUnit = .inches
        if u.physicalSize.width > 0 && u.physicalSize.height > 0 { bed = u.physicalSize }
        let supported = Self.resolutions.filter {
            u.supportedResolutions.contains($0)
        }
        if !supported.isEmpty { dpi = supported }
        deadline = Date().addingTimeInterval(240)
        guard let area = region, let folder = target else {
            guard u.canPerformOverviewScan else { throw Failure("Обзор недоступен") }
            u.overviewResolution = 72
            message = "Обзор планшета…"
            began = true
            s.requestOverviewScan()
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        u.pixelDataType = .RGB
        guard u.supportedResolutions.contains(resolution), u.supportedBitDepths.contains(depth) else {
            throw Failure("Проверь разрешение и поддержку RGB\(depth) сканером")
        }
        let clipped = area.intersection(CGRect(origin: .zero, size: bed))
        guard !clipped.isEmpty else { throw Failure("Выдели область на обзоре") }
        u.bitDepth = depth == 16 ? .depth16Bits : .depth8Bits
        u.resolution = resolution
        u.scanArea = clipped
        let w = Int(ceil(u.scanArea.width * CGFloat(u.resolution)))
        let h = Int(ceil(u.scanArea.height * CGFloat(u.resolution)))
        let bytes = try Frame.captureBytes(w,h,bits: depth)
        guard u.bitDepth.rawValue == depth else { throw Failure("Сканер изменил глубину цвета") }
        if let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free < bytes + max(1024*1024,bytes/8) { throw Failure("Недостаточно места для TIFF") }
        s.transferMode = .fileBased
        s.downloadsDirectory = folder
        s.documentName = "Scan-" + UUID().uuidString
        s.documentUTI = "public.tiff"
        message = "Сканирование · \(u.resolution) dpi"
        began = true
        s.requestScan()
    }

    func cancel() {
        guard active, !closing, !cancelled else { return }
        cancelled = true
        message = "Остановка сканера…"
        deadline = Date().addingTimeInterval(20)
        if began { device?.cancelScan() }
        else if device?.hasOpenSession == true { finish(.failure(CancellationError())) }
    }

    func suspend() {
        guard !sleeping else { return }
        sleeping = true
        resumeButtons = resumeButtons || panel == .ready || panel == .opening
        let current = device
        device = nil
        connected = false
        stopListening()
        if active {
            if began && !closing { current?.cancelScan() }
            complete(.failure(CancellationError()))
        }
        if let current, current.hasOpenSession { closeSession(current) }
    }

    func wake() {
        guard sleeping else { return }
        sleeping = false
        // Обозреватель остаётся активным. Повторно проверяем список после сна,
        // в том числе если USB-устройство не было переподключено.
        for candidate in browser.devices ?? [] {
            deviceBrowser(browser, didAdd: candidate, moreComing: false)
        }
    }

    func shutdown() {
        suspend()
        resumeButtons = false
        browser.stop()
        browser.delegate = nil
    }

    func scannerDevice(_ scanner: ICScannerDevice, didCompleteOverviewScanWithError error: Error?) {
        guard scanner === device, active, began, region == nil else { return }
        if let error { finish(.failure(error)); return }
        guard let cg = scanner.selectedFunctionalUnit.overviewImage else {
            finish(.failure(Failure("Epson не вернул обзор")))
            return
        }
        finish(.success(.overview(Frame(image: cg, dpi: 72))))
    }

    func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        if scanner === device && active && began && region != nil && !closing { file = url }
    }

    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: Error?) {
        guard scanner === device, active, began, region != nil else { return }
        if let error { finish(.failure(error)) }
        else if let file { finish(.success(.file(file))) }
        else { finish(.failure(Failure("TIFF не получен"))) }
    }

    func device(_ d: ICDevice, didEncounterError error: Error?) {
        guard d === device, let error else { return }
        if active { finish(.failure(error)) }
        else if panel != .off {
            stopListening(error.localizedDescription)
            if d.hasOpenSession { closeSession(d) }
        }
    }

    private func finish(_ value: Result<Capture, Error>) {
        guard active, !closing else { return }
        closing = true
        let outcome = cancelled ? .failure(CancellationError()) : value
        result = outcome
        if panel == .ready, device?.hasOpenSession == true, case .success = outcome {
            complete(outcome)
            return
        }
        stopListening()
        deadline = Date().addingTimeInterval(10)
        if let d = device, d.hasOpenSession { closeSession(d) }
        else { complete(outcome) }
    }

    func device(_ d: ICDevice, didCloseSessionWithError error: Error?) {
        let expected = closingSessions.contains(d)
        closingSessions.remove(d)
        guard d === device else { return }
        // Повторное уведомление старого сеанса не относится к новому.
        if !expected && (d.hasOpenSession || openingSessions.contains(d)) { return }
        if !connected {
            guard expected else { return }
            if let error {
                resumeButtons = false
                panelError = error.localizedDescription
            }
            // После подтверждения закрытия Epson ещё может быть занят.
            // Пауза ограничивает частоту запросов, не заменяя didCloseSession.
            guard resumeButtons else { restoreConnection(d); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak d] in
                if let d { self?.restoreConnection(d) }
            }
            return
        }
        stopListening(error?.localizedDescription)
        guard active else { return }
        if let error { complete(.failure(error)) }
        else { complete(result ?? .failure(Failure("Сеанс прерван"))) }
    }

    private func complete(_ value: Result<Capture, Error>) {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        active = false
        result = nil
        let callback = completion
        completion = nil
        callback?(value)
    }
}
