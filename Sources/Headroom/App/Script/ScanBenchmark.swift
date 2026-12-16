import Foundation
import Synchronization

/// The command-line scan benchmark. Wait for the sampler before reading its report.
enum ScanBenchmark {
    private struct Samples {
        var list: [(Double, UInt64)] = []
        var cpuAtQuiet = 0.0
        var timeAtQuiet = 0.0
    }

    /// The scan can finish between samples, or even before the first one.
    struct Progress {
        let readings: [(Double, UInt64)]
        let bytes: UInt64
        let duration: Double

        func seconds(toFraction fraction: Double) -> Double {
            guard bytes > 0 else { return 0 }
            return readings.first { Double($0.1) >= fraction * Double(bytes) }?.0 ?? duration
        }

        var percentAfterASecond: Double {
            guard duration > 1, bytes > 0, let sample = readings.first(where: { $0.0 >= 1 }) else { return 100 }
            return min(100, Double(sample.1) / Double(bytes) * 100)
        }
    }

    static func run() {
        // How fast the picture gets right: when each share of the bytes was known, what the quiet part cost, and the total.
        let env = ProcessInfo.processInfo.environment
        guard let facts = VolumeFacts.read(path: env["HR_PATH"] ?? "/") else {
            print("no disk at \(env["HR_PATH"] ?? "/")")
            exit(1)
        }
        let scan = DiskScan(facts: facts, rules: RuleBook(homePath: NSHomeDirectory()), fullAccess: DiskScan.hasFullDiskAccess())
        let sampled = Mutex(Samples())
        let stop = DispatchSemaphore(value: 0)
        let finished = DispatchGroup()
        let start = DispatchTime.now()
        @Sendable func seconds() -> Double { Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9 }
        @Sendable func cpu() -> Double {
            var r = rusage()
            getrusage(RUSAGE_SELF, &r)
            return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
        }
        finished.enter()
        Thread.detachNewThread {
            defer { finished.leave() }
            while stop.wait(timeout: .now() + .milliseconds(40)) == .timedOut {
                sampled.withLock { samples in
                    samples.list.append((seconds(), scan.knownBytes()))
                    if samples.timeAtQuiet == 0, scan.scanner.isQuiet {
                        samples.timeAtQuiet = seconds()
                        samples.cpuAtQuiet = cpu()
                    }
                }
            }
        }
        let mode: ScanMode = env["HR_MODE"] == "full" ? .full : (env["HR_MODE"] == "quiet" ? .quiet : .firstLook)
        scan.run(mode: mode, threads: max(1, min(128, env["HR_THREADS"].flatMap(Int.init) ?? max(8, ProcessInfo.processInfo.activeProcessorCount))))
        stop.signal()
        finished.wait()
        let samples = sampled.withLock { $0 }
        let t = scan.tree
        let final = t.totals[0] &- t.totals[Int(t.free)] &- t.totals[Int(t.hidden)]
        var scanned: UInt64 = 0
        for i in 0..<t.count where !t.nodes[i].has(NodeFlag.synthetic) { scanned &+= t.nodes[i].bytes }
        let total = t.scanSeconds
        let progress = Progress(readings: samples.list, bytes: scanned, duration: total)
        var line = ""
        for m in [0.5, 0.8, 0.9, 0.95, 0.99] {
            line += String(format: " %2.0f%%:%6.2fs", m * 100, progress.seconds(toFraction: m))
        }
        let after1 = progress.percentAfterASecond
        let quietCPU = samples.timeAtQuiet > 0 ? (cpu() - samples.cpuAtQuiet) / max(total - samples.timeAtQuiet, 0.01) : 0
        print(
            String(
                format: "%@  after 1 s: %.0f%%  quiet from %.2f s, using %.1f cores  total %.2f s  %u files  %d nodes  %@ on the ring", line, after1,
                samples.timeAtQuiet, quietCPU, total, t.totalFiles[0], t.count, formatBytes(final)))
        if env["HR_PATH"] != nil {
            for c in t.children(0) {
                print("  \(t.name(c))  \(formatBytes(t.totals[Int(c)]))")
                for g in t.children(c).prefix(8) {
                    print("    \(t.name(g))  \(formatBytes(t.totals[Int(g)]))\(t.nodes[Int(g)].has(NodeFlag.denied) ? "  denied" : "")")
                }
            }
        }
    }
}
