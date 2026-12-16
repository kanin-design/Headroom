import AppKit
import QuartzCore
@_spi(Diagnostics) import SunburstKit

/// Summarizes the frame notes collected while the ring is being drawn.
enum ScriptPacingReport {
    static func make(_ all: [RingDrawer.FrameNote], interval: Double, since start: CFTimeInterval, label: String) -> String {
        // The last frames drawn may still be on their way to the screen: only those meant for it 100 ms ago or earlier count.
        let cutoff = CACurrentMediaTime() - 0.1
        let notes = Array(all.prefix { $0.target <= cutoff })

        func percentile(_ values: [Double], _ p: Double) -> Double {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * p)]
        }

        var hitches = 0, missed = 0, longest = 0.0, uneven = 0
        var when: [String] = []
        for i in notes.indices.dropFirst() where !notes[i].restarted && notes[i].presented > 0 && notes[i - 1].presented > 0 {
            let gap = notes[i].presented - notes[i - 1].presented
            longest = max(longest, gap)
            let refreshes = Int((gap / interval).rounded())
            if refreshes > 1 {
                hitches += 1
                missed += refreshes - 1
                when.append(
                    String(
                        format: "%.0f ms (frame %d of its run)", (notes[i].target - start) * 1000,
                        i - (notes[...i].lastIndex(where: \.restarted) ?? 0)))
            }
            // The picture moved on by a different time than passed on screen: it would look uneven even with no frame missed.
            if abs(notes[i].dt - gap) > interval * 0.5 { uneven += 1 }
        }

        let runs = notes.filter(\.restarted).count
        let unseenAt = notes.indices.filter { notes[$0].presented == 0 }
        let unseen = unseenAt.count
        // A run's frames drawn before its first one reached the screen leave no gap between frames that did.
        var atStart = 0, waiting = true
        for note in notes {
            if note.restarted { waiting = true }
            if note.presented > 0 { waiting = false } else if waiting { atStart += 1 }
        }

        let cpu = notes.map(\.cpu), wait = notes.map(\.wait), gpu = notes.map(\.gpu).filter { $0 > 0 }
        return String(
            format:
                "pacing %@: %d frames in %d runs, %d hitches (%d refreshes missed), longest gap %.1f ms, %d never shown (%d at a run's start), %d uneven; each frame cpu %.2f/%.2f/%.2f ms, drawable wait %.2f/%.2f/%.2f ms, gpu %.2f/%.2f/%.2f ms (median/95%%/most)",
            label as NSString, notes.count, runs, hitches, missed, longest * 1000, unseen, atStart, uneven,
            percentile(cpu, 0.5), percentile(cpu, 0.95), cpu.max() ?? 0, percentile(wait, 0.5), percentile(wait, 0.95),
            wait.max() ?? 0, percentile(gpu, 0.5), percentile(gpu, 0.95), gpu.max() ?? 0)
            + (when.isEmpty ? "" : "\n  hitches at " + when.joined(separator: ", "))
            + (unseenAt.isEmpty || unseen == notes.count
                ? "" : "\n  never shown: frames " + unseenAt.prefix(20).map(String.init).joined(separator: ", ") + " of \(notes.count)")
            + "\n  runs start at "
            + notes.indices.filter { notes[$0].restarted }.map { String(format: "%.0f ms", (notes[$0].target - start) * 1000) }.joined(
                separator: ", ")
    }
}

/// Measures how busy the main thread is, including the longest time it has been away from the run loop.
final class MainThreadMeter {
    private var observer: CFRunLoopObserver?
    private var wokeAt = 0.0
    private(set) var busy = 0.0, longest = 0.0, over16 = 0, over50 = 0
    /// How many times the main thread woke for under 1 ms, 1 to 2, 2 to 4, 4 to 8, 8 to 16, and longer, and the time in each.
    private(set) var wakes = [Int](repeating: 0, count: 6), wakeTime = [Double](repeating: 0, count: 6)
    /// When each stall over 16 ms began, in ms from the start, and how long it was.
    private(set) var stalls: [(at: Double, ms: Double)] = []
    private let began = CFAbsoluteTimeGetCurrent()
    private let cpuAtStart = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)

    init() {
        observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0
        ) { [weak self] _, activity in
            guard let self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if activity == .afterWaiting {
                self.wokeAt = now
            } else if self.wokeAt > 0 {
                let ms = (now - self.wokeAt) * 1000
                self.busy += ms
                self.longest = max(self.longest, ms)
                let bucket = ms < 1 ? 0 : ms < 2 ? 1 : ms < 4 ? 2 : ms < 8 ? 3 : ms < 16 ? 4 : 5
                self.wakes[bucket] += 1
                self.wakeTime[bucket] += ms
                if ms > 16 {
                    self.over16 += 1
                    self.stalls.append(((self.wokeAt - self.began) * 1000, ms))
                }
                if ms > 50 { self.over50 += 1 }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func report(_ label: String) {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        let total = (CFAbsoluteTimeGetCurrent() - began) * 1000
        let cpu = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpuAtStart) / 1e6
        print(
            String(
                format: "meter %-30@ cpu %5.1f%%, main %4.1f%%, longest %5.1f ms, over 16 ms %3d, over 50 ms %3d", label as NSString,
                cpu / total * 100, busy / total * 100, longest, over16, over50))
        let names = ["under 1 ms", "1 to 2", "2 to 4", "4 to 8", "8 to 16", "over 16"]
        print("  wakes: " + zip(names, zip(wakes, wakeTime)).map { String(format: "%@ %d (%.0f ms)", $0, $1.0, $1.1) }.joined(separator: ", "))
        if !stalls.isEmpty { print("  stalls at " + stalls.map { String(format: "%.0f ms for %.0f", $0.at, $0.ms) }.joined(separator: ", ")) }
    }
}
