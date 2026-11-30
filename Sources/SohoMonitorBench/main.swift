import Darwin
import Foundation

// Micro-benchmarks of the hot Core functions (issue #114). Opt-in: nothing in `swift test` or CI runs this.
// Usage: swift run -c release SohoMonitorBench [filter] [--json <file>]

let usage = """
    usage: SohoMonitorBench [filter] [--json <file>]
      filter         run only the benchmarks whose name contains it (case-insensitive)
      --json <file>  also write the figures as JSON
    Run it with `swift run -c release`: figures from a debug build are meaningless.
    """

/// Colour only on a terminal and without NO_COLOR (https://no-color.org).
let useColor = isatty(STDOUT_FILENO) != 0 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
func paint(_ code: String, _ text: String) -> String { useColor ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text }
func warn(_ text: String) { FileHandle.standardError.write(Data((paint("33", "warn") + " " + text + "\n").utf8)) }
func ko(_ text: String) { FileHandle.standardError.write(Data((paint("31", "ko") + " " + text + "\n").utf8)) }

struct Figure: Codable {
    let name: String
    let nsPerOp: Double
    let iterations: Int
}

let rounds = 5
/// A round must last this long (ns) to drown the clock's resolution.
let calibrationTarget: UInt64 = 20_000_000

func elapsed(_ iterations: Int, _ run: () -> Void) -> UInt64 {
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<iterations { run() }
    return DispatchTime.now().uptimeNanoseconds - start
}

/// Doubles the iteration count until a round lasts `calibrationTarget`, then takes the median of `rounds` rounds.
func measure(_ benchmark: Benchmark) -> Figure {
    // Warm-up: the first call pays for lazy initialisation (caches, formatters) and would stop the calibration early.
    for _ in 0..<3 { benchmark.run() }
    var iterations = 1
    while elapsed(iterations, benchmark.run) < calibrationTarget, iterations < 1 << 28 { iterations *= 2 }
    let perOp = (0..<rounds).map { _ in Double(elapsed(iterations, benchmark.run)) / Double(iterations) }.sorted()
    return Figure(name: benchmark.name, nsPerOp: perOp[rounds / 2], iterations: iterations)
}

func format(_ figure: Figure, width: Int) -> String {
    let name = figure.name.padding(toLength: width, withPad: " ", startingAt: 0)
    let value = String(format: "%14.1f ns/op", figure.nsPerOp)
    return "\(name) \(value) \(String(format: "%10d", figure.iterations)) iterations"
}

// Arguments.
var filter: String?
var jsonPath: String?
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "-h", "--help":
        print(usage)
        exit(0)
    case "--json":
        guard !arguments.isEmpty else {
            ko("--json needs a file path")
            exit(64)
        }
        jsonPath = arguments.removeFirst()
    default:
        guard filter == nil, !argument.hasPrefix("--") else {
            ko("unexpected argument: \(argument)\n\(usage)")
            exit(64)
        }
        filter = argument
    }
}

#if DEBUG
    warn("debug build: the figures are meaningless, use `swift run -c release SohoMonitorBench`")
#endif

// The repository root: this file is Sources/SohoMonitorBench/main.swift; the working directory is the fallback.
let sourceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
let repository =
    FileManager.default.fileExists(atPath: sourceRoot.appendingPathComponent("Package.swift").path)
    ? sourceRoot : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

let all: [Benchmark]
do {
    all = try Benchmarks.all(repository: repository)
} catch let error as MissingFixture {
    ko("fixture missing: \(error.path)")
    exit(1)
} catch {
    ko("\(error)")
    exit(1)
}

let selected = all.filter { filter == nil || $0.name.localizedCaseInsensitiveContains(filter ?? "") }
guard !selected.isEmpty else {
    ko("no benchmark matches \"\(filter ?? "")\"; available:")
    for benchmark in all { FileHandle.standardError.write(Data(("  " + benchmark.name + "\n").utf8)) }
    exit(1)
}

let interactive = isatty(STDERR_FILENO) != 0
let width = selected.map(\.name.count).max() ?? 0
var figures: [Figure] = []
for benchmark in selected {
    if interactive { FileHandle.standardError.write(Data("\r\u{1B}[K  running \(benchmark.name)...".utf8)) }
    let figure = measure(benchmark)
    figures.append(figure)
    if interactive { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }
    print(format(figure, width: width))
}

if let jsonPath {
    do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(figures).write(to: URL(fileURLWithPath: jsonPath))
        print(paint("32", "ok") + " wrote \(jsonPath)")
    } catch {
        ko("cannot write \(jsonPath): \(error.localizedDescription)")
        exit(1)
    }
}
