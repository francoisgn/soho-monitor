import Foundation
import SohoMonitorCore

/// One micro-benchmark: `run` is one operation, repeated `iterations` times per round by the runner.
struct Benchmark {
    let name: String
    let run: () -> Void
}

/// A fixture the repository ships is missing: reported by the runner with its path.
struct MissingFixture: Error {
    let path: String
}

/// Keeps a result alive so that the optimiser cannot drop the call that produced it.
@inline(never)
@_optimize(none)
func blackHole<T>(_ value: T) {
    withExtendedLifetime(value) {}
}

/// The hot pure functions of `SohoMonitorCore` (issue #114): what a sampling tick, a card body and a disk scan call.
/// Inputs are built here or read from the repository's anonymised fixtures: no real path, host or account.
enum Benchmarks {
    /// `repository` is the root of the repository (fixtures: `Tests/.../Fixtures`, `config/example.yaml`).
    static func all(repository: URL) throws -> [Benchmark] {
        let fixtures = "Tests/SohoMonitorCoreTests/Fixtures/Synology/"
        let storage = try read(repository, fixtures + "storage-load-info-v1.json")
        let docker = try read(repository, fixtures + "docker-container-list-v1-paged.json")
        let config = String(decoding: try read(repository, "config/example.yaml"), as: UTF8.self)
        let claude = [
            Benchmark(name: "ConfigParser.parse (config/example.yaml)") {
                blackHole(try? ConfigParser.parse(config, home: "/Users/me", directoryExists: { _ in true }))
            },
            Benchmark(name: "ClaudeUsageParser.parse") {
                blackHole(ClaudeUsageParser.parse(claudeOutput, fetchedAt: Date(timeIntervalSince1970: 1_795_000_000)))
            },
        ]
        return system() + disk() + synology(storage: storage, docker: docker) + claude
    }

    private static func read(_ repository: URL, _ path: String) throws -> Data {
        let url = repository.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url) else { throw MissingFixture(path: url.path) }
        return data
    }

    // MARK: System (each sampling tick, each system card body)

    private static func system() -> [Benchmark] {
        let cores = 10
        let old = CPUTicks(
            cores: (0..<cores).map { CoreTicks(user: UInt32($0) * 100, system: 50, idle: 1_000, nice: 0) })
        let new = CPUTicks(
            cores: (0..<cores).map { CoreTicks(user: UInt32($0) * 100 + 60, system: 70, idle: 1_040, nice: 0) })
        let pages = VMPageCounts(
            free: 20_000, active: 400_000, inactive: 300_000, speculative: 10_000, wired: 200_000,
            compressed: 100_000, purgeable: 30_000, external: 150_000)
        let reading = MemoryReading(
            pages: pages, pageSize: 16_384, total: 16 << 30, swap: SwapUsage(total: 8 << 30, used: 2 << 30),
            pressure: .normal)
        var ring = RingBuffer<Double>(capacity: 120)
        for index in 0..<150 { ring.append(Double(index % 100) / 100) }
        let history = ring.elements
        return [
            Benchmark(name: "MachCPU.ticks") { blackHole(try? MachCPU.ticks()) },
            Benchmark(name: "CPUUsage.between (\(cores) cores)") { blackHole(CPUUsage.between(old, new)) },
            Benchmark(name: "MachMemory.pages") { blackHole(try? MachMemory.pages()) },
            Benchmark(name: "MachMemory.swapUsage") { blackHole(MachMemory.swapUsage()) },
            Benchmark(name: "SystemInterfaces.read (lo0)") { blackHole(try? SystemInterfaces.read("lo0")) },
            Benchmark(name: "RingBuffer.elements (120)") { blackHole(ring.elements) },
            Benchmark(name: "SparklineScale.normalized unit (120)") {
                blackHole(SparklineScale.normalized(history, domain: .unit))
            },
            Benchmark(name: "SparklineScale.normalized auto (120)") {
                blackHole(SparklineScale.normalized(history, domain: .auto))
            },
            Benchmark(name: "PercentFormat.whole") { blackHole(PercentFormat.whole(0.4231)) },
            Benchmark(name: "MemoryReading.usedOfTotal") { blackHole(reading.usedOfTotal) },
            Benchmark(name: "MemoryReading.breakdown") { blackHole(reading.breakdown) },
        ]
    }

    // MARK: Disk (each disk card body, each scan)

    private static func disk() -> [Benchmark] {
        let groupNames = ["Documents", "Media", "Developer", "Apps", "Mail", "Cloud", "Games", "Backups"]
        var categories = (0..<19).map { index in
            CategoryUsage(
                group: groupNames[index % groupNames.count], label: "Category \(index)",
                bytes: Int64(index + 1) * 3_000_000_000)
        }
        categories.append(CategoryUsage(group: DiskSnapshot.macOSGroup, label: "System", bytes: 25_000_000_000))
        categories.append(CategoryUsage(group: DiskSnapshot.otherGroup, label: "Other", bytes: 9_000_000_000))
        let snapshot = DiskSnapshot(
            updated: Date(timeIntervalSince1970: 1_795_000_000), duration: 60, volume: "Macintosh HD",
            total: 1_000_000_000_000, used: 640_000_000_000, free: 360_000_000_000, categories: categories, tops: [])
        let groups = DiskSummary.groups(of: snapshot)
        let duOutput = (["80000\t/bench/dir"] + (0..<2_000).map { "\(($0 % 997) + 1)\t/bench/dir/sub \($0)" })
            .joined(separator: "\n")
        let measurements = (0..<200).map {
            DuMeasurement(
                path: "/bench/area/path-\($0)", bytes: 1_000_000, children: [], partial: false)
        }
        return [
            Benchmark(name: "DiskSummary.groups (21 categories)") { blackHole(DiskSummary.groups(of: snapshot)) },
            Benchmark(name: "DiskBar.layout (\(groups.count) groups)") {
                blackHole(DiskBar.layout(groups: groups, free: snapshot.free, scale: snapshot.total, width: 320))
            },
            Benchmark(name: "DiskSummary.compactLegend (limit 6)") {
                blackHole(DiskSummary.compactLegend(groups, limit: 6))
            },
            Benchmark(name: "ByteFormat.short") { blackHole(ByteFormat.short(Int64(123_456_789_012))) },
            Benchmark(name: "DuOutput.parse (2000 lines)") {
                blackHole(DuOutput.parse(path: "/bench/dir", stdout: duOutput, stderr: ""))
            },
            // `isCounted` and `countedBelow` scan every counted path at each call: quadratic, hence 200 in one op.
            Benchmark(name: "DiskTally.add (200 counted paths, one fill)") {
                var tally = DiskTally()
                tally.startCategory(group: "Bench", label: "Bench")
                for measurement in measurements { tally.add(measurement) }
                blackHole(tally)
            },
        ]
    }

    // MARK: Synology

    private static func synology(storage: Data, docker: Data) -> [Benchmark] {
        [
            Benchmark(name: "NASStorage.decode (fixture)") { blackHole(try? NASStorage.decode(storage)) },
            Benchmark(name: "NASContainerList.decode (fixture)") {
                blackHole(try? NASContainerList.decode(docker, expectedStopped: []))
            },
        ]
    }

    /// Figures of the spike, no identifier (same shape as the tests' `ClaudeFixtures.max`).
    private static let claudeOutput = CommandOutput(
        stdout: Data(
            """
            {"subscription_type":"max","rate_limits_available":true,"limits":[
             {"kind":"session","group":"session","percent":15,"severity":"normal",
              "resets_at":"2026-11-27T12:00:00.174192+00:00","scope_model":null,"is_active":false},
             {"kind":"weekly_all","group":"weekly","percent":82.5,"severity":"warning",
              "resets_at":"2026-11-30T00:00:00+00:00","scope_model":null,"is_active":true},
             {"kind":"weekly_scoped","group":"weekly","percent":6,"severity":"critical",
              "resets_at":"2026-11-30T00:00:00.174364+00:00","scope_model":"Fable","is_active":false}]}
            """.utf8),
        stderr: Data(), status: 0)
}
