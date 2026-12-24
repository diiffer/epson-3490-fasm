import Foundation
import Combine

// Запускать только с тестовым листом и свободным планшетом.
@main
struct ScanFlow {
    static let scanner = Scanner()
    static let folder = URL(fileURLWithPath: "build/scan-test", isDirectory: true)
        .appendingPathComponent(UUID().uuidString)
    static var connection: AnyCancellable?
    static var stage = 0

    static func main() {
        setbuf(stdout, nil)
        guard CommandLine.arguments.last == "--test-sheet" else { exit(2) }
        connection = scanner.$connected.filter { $0 }.first().sink { _ in
            DispatchQueue.main.async { next() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+20) {
            if !scanner.connected { print("Нет подключения"); exit(1) }
        }
        RunLoop.main.run()
    }

    static func next() {
        print("Stage", stage)
        let area = CGRect(x: 0, y: 0, width: 210.0/25.4, height: 297.0/25.4)
        scanner.capture(area: stage == 0 ? nil : area, dpi: 300, folder: folder) { result in
            do {
                switch try result.get() {
                case .overview(let frame):
                    print("Overview", frame.w, frame.h, scanner.bed)
                case .file(let url):
                    guard stage != 1 else { throw Failure("Запрос отмены не сработал") }
                    let f = try Frame.load(url)
                    print("Scan", f.w, f.h, f.dpi)
                    guard abs(f.w-2480) <= 1, abs(f.h-3508) <= 1 else { throw Failure("Не A4") }
                    let output = folder.appendingPathComponent("test-\(stage).png")
                    try f.save(output)
                    let saved = try Frame.load(output)
                    guard saved.w == f.w, saved.h == f.h else { throw Failure("Ошибка PNG") }
                    print("PNG OK")
                }
            } catch is CancellationError where stage == 1 { print("Cancelled") }
            catch { print(error.localizedDescription); exit(1) }
            stage += 1
            if stage > 3 { scanner.shutdown(); exit(0) }
            DispatchQueue.main.asyncAfter(deadline: .now()+2) { next() }
        }
        if stage == 1 {
            DispatchQueue.main.asyncAfter(deadline: .now()+7) {
                if stage == 1 { print(scanner.message); scanner.cancel() }
            }
        }
    }
}
