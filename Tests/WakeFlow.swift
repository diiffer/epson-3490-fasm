import Foundation
import ImageCaptureCore

// Реальные методы Scanner, но момент ответа драйвера выбирает тест.
private final class EpsonStub: ICScannerDevice {
    var opened = false
    var opens = 0
    var closes = 0
    override var hasOpenSession: Bool { opened }
    override func requestOpenSession() { opens += 1 }
    override func requestCloseSession() { closes += 1 }

    func ready(_ scanner: Scanner) {
        opened = true
        scanner.device(self, didOpenSessionWithError: nil)
        scanner.deviceDidBecomeReady(self)
    }

    func closed(_ scanner: Scanner) {
        opened = false
        scanner.device(self, didCloseSessionWithError: nil)
        let until = Date().addingTimeInterval(2)
        while !scanner.connected && Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}

@main
struct WakeFlow {
    static func main() {
        let scanner = Scanner(discover: false)
        defer { scanner.shutdown() }
        let first = EpsonStub()
        scanner.attach(first)
        scanner.listen(true)
        first.ready(scanner)
        precondition(scanner.panel == .ready)
        scanner.suspend()
        scanner.wake()
        scanner.attach(first)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        scanner.listen(true)
        var blocked = false
        scanner.capture(area: nil, dpi: 72, folder: FileManager.default.temporaryDirectory) {
            if case .failure = $0 { blocked = true }
        }
        precondition(blocked && first.opens == 1 && first.closes == 1)
        scanner.suspend()
        scanner.wake()
        scanner.attach(first)
        precondition(first.closes == 1 && first.opens == 1)
        first.closed(scanner)
        precondition(first.opens == 2 && scanner.panel == .opening)
        scanner.device(first, didCloseSessionWithError: nil)
        first.ready(scanner)
        scanner.device(first, didCloseSessionWithError: nil)
        precondition(scanner.panel == .ready)
        print("Delayed close and repeated sleep OK")

        scanner.suspend()
        first.closed(scanner)
        scanner.wake()
        scanner.attach(first)
        scanner.attach(first)
        precondition(first.opens == 3)
        scanner.suspend()
        scanner.wake()
        scanner.attach(first)
        first.ready(scanner)
        precondition(first.opens == 3 && first.closes == 3 && !scanner.connected)
        first.closed(scanner)
        first.ready(scanner)
        precondition(first.opens == 4 && scanner.panel == .ready)
        print("Fast close and sleep during open OK")

        scanner.suspend()
        scanner.wake()
        scanner.attach(first)
        scanner.didRemove(first)
        let second = EpsonStub()
        scanner.attach(second)
        second.ready(scanner)
        first.closed(scanner)
        scanner.didRemove(first)
        precondition(scanner.panel == .ready && second.opens == 1 && second.closes == 0)
        scanner.listen(false)
        scanner.suspend()
        scanner.wake()
        scanner.attach(second)
        second.closed(scanner)
        precondition(scanner.connected && scanner.panel == .off && second.opens == 1 && second.closes == 1)
        print("Replacement, late callback and manual switch-off OK")

        var cancellations = 0
        scanner.capture(area: nil, dpi: 72, folder: FileManager.default.temporaryDirectory) {
            if case .failure(let error) = $0, error is CancellationError { cancellations += 1 }
        }
        scanner.suspend()
        scanner.wake()
        scanner.attach(second)
        second.ready(scanner)
        second.closed(scanner)
        precondition(cancellations == 1 && scanner.connected && !scanner.active && second.opens == 2)
        print("Capture interrupted by sleep OK")

        scanner.listen(true)
        second.ready(scanner)
        scanner.suspend()
        scanner.wake()
        scanner.attach(second)
        second.closed(scanner)
        let before = second.opens
        scanner.device(second, didOpenSessionWithError: Failure("Занят"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        precondition(second.opens == before + 1)
        second.ready(scanner)
        precondition(scanner.panel == .ready)
        scanner.suspend()
        scanner.wake()
        scanner.attach(second)
        second.closed(scanner)
        scanner.device(second, didOpenSessionWithError: Failure("Занят"))
        scanner.suspend()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        precondition(second.opens == before + 2 && !scanner.connected)
        print("Transient open failure and retry cancellation OK")
    }
}
