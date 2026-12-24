import Foundation

func run() throws {
    let args = CommandLine.arguments
    guard (4...5).contains(args.count), let jobs = UInt8(args[3]), (1...8).contains(jobs) else {
        throw Failure("Usage: scan-client input.ppm output.pgm workers [threshold|median]")
    }
    let median = args.count == 5 && args[4] == "median"
    let threshold = args.count == 5 ? UInt8(args[4]) : nil
    if args.count == 5 && !median && threshold == nil { throw Failure("Порог должен быть от 0 до 255") }

    // Формат заголовка соответствует ToPPM и Tests/fixture.c
    let input = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
    guard let end = input.prefix(64).range(of: Data("\n255\n".utf8))?.upperBound,
          let header = String(data: input.prefix(end), encoding: .ascii) else {
        throw Failure("Ожидается PPM P6 от ToPPM")
    }
    let fields = header.split(whereSeparator: { $0.isWhitespace })
    guard fields.count == 4, fields[0] == "P6", fields[3] == "255",
          let w = Int(fields[1]), let h = Int(fields[2]), w > 0, h > 0,
          w <= limit / 3 / h, input.count - end == w * h * 3 else {
        throw Failure("Проверь размеры и длину RGB8 (максимум 128 МиБ)")
    }

    let pixels = try ScanRequest().process(input.dropFirst(end), width: w, height: h,
                                           jobs: jobs, threshold: threshold, median: median)
    var pgm = Data("P5\n\(w) \(h)\n255\n".utf8)
    pgm.append(pixels)
    try pgm.write(to: URL(fileURLWithPath: args[2]), options: .withoutOverwriting)
    print("\(w) × \(h), процессов: \(min(Int(jobs), h))")
}

@main
struct ScanCLI {
    static func main() {
        do {
            try run()
        } catch {
            let message = (error as? Failure)?.message ?? error.localizedDescription
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
