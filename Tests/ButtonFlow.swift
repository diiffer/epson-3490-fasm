import Foundation
import ImageCaptureCore

@main
struct ButtonFlow {
    static func main() {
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
