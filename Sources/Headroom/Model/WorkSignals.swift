import Foundation
import Synchronization

/// Cooperative cancellation and single-bit status shared by scan and I/O workers.
final class LockedFlag: Sendable {
    private let flag = Atomic<Bool>(false)
    var value: Bool {
        get { flag.load(ordering: .acquiring) }
        set { flag.store(newValue, ordering: .releasing) }
    }
}

/// For progress that's reported far more often than anyone can see: says yes at most once in each interval, from any thread.
final class Pace: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: TimeInterval
    private var last = 0.0

    init(every interval: TimeInterval = 0.1) { self.interval = interval }

    func isDue() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard now - last >= interval else { return false }
        last = now
        return true
    }
}
