import Foundation
import Combine
import ImageCaptureCore

@main
struct ButtonFlow {
    static func main() {
        setbuf(stdout, nil)
        let cases: [(String, EpsonButton)] = [
            ("ICButtonTypeWeb", .pdf), ("ICButtonTypeMail", .mail),
            ("ICButtonTypeCopy", .copy), ("ICButtonTypeScan", .start)
        ]
        for (event, key) in cases { precondition(EpsonButton(event: event) == key) }
        precondition(EpsonButton(event: "unknown") == nil)
        print("Button mapping OK")
        guard CommandLine.arguments.contains("--device") else { return }
        let scanner = Scanner()
        defer { scanner.shutdown() }
        func wait(_ condition: () -> Bool) {
            let end = Date().addingTimeInterval(32)
            while !condition() && Date() < end && scanner.panelError == nil {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            guard condition() else { print(scanner.panelError ?? "No response"); exit(1) }
        }
        wait { scanner.connected }
        scanner.suspend()
        precondition(!scanner.connected && scanner.panel == .off)
        scanner.wake()
        wait { scanner.connected }
        precondition(scanner.panel == .off)
        print("Opening initial session")
        scanner.listen(true)
        wait { scanner.panel == .ready }
        scanner.suspend()
        precondition(!scanner.connected && scanner.panel == .off)
        print("Restoring session")
        scanner.wake()
        wait { scanner.connected && scanner.panel == .ready }
        print("Wake and button restoration OK")
        if CommandLine.arguments.contains("--press") {
            var received = Set<EpsonButton>()
            let events = scanner.presses.sink { key in
                received.insert(key)
                print("Button", key.rawValue)
            }
            print("Waiting for four buttons")
            let end = Date().addingTimeInterval(120)
            while received.count < cases.count && Date() < end && scanner.panel == .ready {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            events.cancel()
            print("Received", received.count, "of", cases.count)
            if received.count != cases.count {
                scanner.listen(false)
                wait { scanner.panel == .off }
                scanner.shutdown()
                exit(1)
            }
        }
        scanner.listen(false)
        wait { scanner.panel == .off }
        for _ in 0..<2 {
            scanner.listen(true)
            wait { scanner.panel == .ready }
            print("Ready")
            scanner.listen(false)
            wait { scanner.panel == .off }
            print("Closed")
        }
    }
}
