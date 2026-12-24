import Foundation

/// One run of Backup's work, as the panel shows it while it goes and after: every file with what became of it, how far
/// the whole run has got in bytes, and how fast it's going.
@MainActor
@Observable
final class DriveJob {
    enum Kind: Equatable { case move, copy, bringBack, copyToMac, verify, deleteFromDrive }

    enum Step: Equatable {
        case waiting
        case copying
        case checking
        case done(String)
        case failed(String)
        case stopped

        var isOver: Bool {
            switch self {
            case .done, .failed, .stopped: true
            default: false
            }
        }
    }

    struct Entry: Identifiable, Equatable {
        var id: String
        var title: String
        var bytes: UInt64
        var step: Step = .waiting
    }

    let kind: Kind
    let title: String
    let driveName: String
    let started = Date()
    private(set) var entries: [Entry]
    private(set) var finished: Date?
    private(set) var current: Int?
    /// How many times a file is read: once to copy it and once more to check the copy, or once to check it.
    let passes: UInt64
    /// Everything that's read, for all the files.
    let work: UInt64
    let totalBytes: UInt64
    private(set) var doneCount = 0
    private(set) var failedCount = 0
    private(set) var doneBytes: UInt64 = 0
    /// What a move's originals take in the Trash: what emptying it frees.
    private(set) var released: UInt64 = 0
    /// What this Mac got back once the Trash was emptied, when that has been done from here.
    var freed: UInt64?
    private var completed = 0
    private(set) var workDone: UInt64 = 0
    /// Bytes a second, smoothed, so the time left doesn't jump about.
    private(set) var speed: Double = 0
    let stop = LockedFlag()
    /// Where a move or a copy goes, and the drive's room when it began, for the bar that fills as files land.
    struct Room: Equatable {
        var place: String
        var shortPlace: String
        var capacity: UInt64
        var free: UInt64
    }
    var room: Room?
    /// What the disk it's moved from, or back to, is called.
    @ObservationIgnored var source = SourceName.mac
    /// Who picked what's being moved, when an agent did.
    var agent: String?
    /// What's been written to where it goes so far: every file copied there, and as much as has gone of the one it's on.
    private(set) var landed: UInt64 = 0
    @ObservationIgnored private var landedBefore: UInt64 = 0
    @ObservationIgnored private var doneBeforeCurrent: UInt64 = 0
    @ObservationIgnored private var lastSample: (time: Date, work: UInt64)?

    init(kind: Kind, title: String, driveName: String, entries: [Entry]) {
        self.kind = kind
        self.title = title
        self.driveName = driveName
        self.entries = entries
        passes = kind == .verify || kind == .deleteFromDrive ? 1 : 2
        totalBytes = entries.reduce(0) { $0.addingClamped($1.bytes) }
        work = max(passes == 1 ? totalBytes : totalBytes.addingClamped(totalBytes), 1)
    }

    var isRunning: Bool { finished == nil }
    var fraction: Double { min(Double(workDone) / Double(work), 1) }
    private var wasStopped: Bool { stop.value }
    /// Stopped with some of it left undone.
    var endedEarly: Bool { !isRunning && entries.contains { $0.step == .stopped } }

    var fileFraction: Double {
        guard let current else { return 0 }
        let inFile = workDone - min(workDone, doneBeforeCurrent)
        return min(Double(inFile) / max(Double(entries[current].bytes) * Double(passes), 1), 1)
    }

    /// Seconds left at the speed it's going, once there's a speed to go by.
    var timeLeft: TimeInterval? {
        guard isRunning, speed > 1_000_000, Date().timeIntervalSince(started) > 2 else { return nil }
        return Double(work &- min(workDone, work)) / speed
    }

    func begin(_ index: Int) {
        guard isRunning, entries.indices.contains(index), entries[index].step == .waiting else { return }
        current = index
        doneBeforeCurrent = workDone
        entries[index].step = passes == 1 ? .checking : .copying
    }

    /// Reports are posted asynchronously and can arrive late or out of order.
    func progress(_ index: Int, phase: DriveMover.Progress.Phase, bytes: UInt64, of size: UInt64) {
        guard current == index, !entries[index].step.isOver else { return }
        let checking = passes == 1 || phase == .checking
        if !checking && entries[index].step == .checking { return }
        let read = min(bytes, size)
        let inFile = passes == 2 && checking ? size.addingClamped(read) : read
        workDone = max(workDone, doneBeforeCurrent.addingClamped(inFile))
        if passes == 2 { landed = max(landed, landedBefore.addingClamped(checking ? size : read)) }
        if checking, entries[index].step != .checking { entries[index].step = .checking }
        sample()
    }

    func finish(_ index: Int, _ step: Step, released bytesLetGo: UInt64 = 0) {
        guard current == index, !entries[index].step.isOver, step.isOver else { return }
        let bytes = entries[index].bytes
        entries[index].step = step
        completed += 1
        let read = workDone
        workDone = doneBeforeCurrent.addingClamped(passes == 1 ? bytes : bytes.addingClamped(bytes))
        doneBeforeCurrent = workDone
        current = nil
        if case .done = step {
            doneCount += 1
            doneBytes = doneBytes.addingClamped(bytes)
            if kind == .move { released = released.addingClamped(bytesLetGo) }
            if passes == 2 { landedBefore = landedBefore.addingClamped(bytes) }
        } else {
            if case .failed = step { failedCount += 1 }
            // The rest of it is passed over, not read, so it says nothing about how fast this goes.
            lastSample?.work += workDone - min(read, workDone)
        }
        // A copy that failed is taken away again, so only what's done stays landed.
        landed = landedBefore
        sample()
    }

    func end() {
        for i in entries.indices where !entries[i].step.isOver { entries[i].step = .stopped }
        current = nil
        finished = Date()
    }

    private func sample() {
        let now = Date()
        guard let last = lastSample else {
            lastSample = (now, workDone)
            return
        }
        let seconds = now.timeIntervalSince(last.time)
        guard seconds >= 0.5 else { return }
        let instant = Double(workDone &- min(last.work, workDone)) / seconds
        speed = speed == 0 ? instant : speed * 0.8 + instant * 0.2
        lastSample = (now, workDone)
    }

    /// One line on how it's going: how many, how fast and how long is left; afterwards, how long it took and how fast.
    var status: String {
        // Afterwards the title says how it ended, so this says how long it took.
        if let finished {
            let seconds = finished.timeIntervalSince(started)
            var parts = [UIText.Inspector.Backup.took(Self.duration(seconds))]
            if kind != .deleteFromDrive, seconds >= 1, doneBytes > 0 {
                parts.append(UIText.Inspector.Backup.perSecond(formatBytes(Self.rate(Double(doneBytes) / seconds))))
            }
            return parts.joined(separator: UIText.Shared.factsSeparator)
        }
        var parts = [UIText.Inspector.Backup.runProgress(completed, of: entries.count)]
        if speed > 0 { parts.append(UIText.Inspector.Backup.perSecond(formatBytes(Self.rate(speed)))) }
        if let left = timeLeft { parts.append(UIText.Inspector.Backup.timeLeft(Self.duration(left))) }
        return parts.joined(separator: UIText.Shared.factsSeparator)
    }

    private static func rate(_ value: Double) -> UInt64 {
        guard value > 0 else { return 0 }
        return value < Double(UInt64.max) ? UInt64(value) : .max
    }

    /// 12 s, 4 min, 1 h 5 min.
    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return UIText.Inspector.Backup.seconds(max(s, 1)) }
        if s < 3600 { return UIText.Inspector.Backup.minutes(s / 60) }
        return UIText.Inspector.Backup.hoursMinutes(s / 3600, (s % 3600) / 60)
    }

    /// One line on how it ended.
    var summary: String {
        let n = doneCount, failed = failedCount
        let what =
            switch kind {
            case .move: UIText.Inspector.Backup.movedFiles(n, to: driveName)
            case .copy: UIText.Inspector.Backup.copiedFiles(n, to: driveName)
            case .bringBack: UIText.Inspector.Backup.filesBack(n, on: source.inText)
            case .copyToMac: UIText.Inspector.Backup.filesCopied(n, to: source.inText)
            case .verify: UIText.Inspector.Backup.filesVerified(n)
            case .deleteFromDrive: UIText.Inspector.Backup.filesInDriveTrash(n, of: driveName)
            }
        var parts = [what]
        if kind != .verify, n > 0 { parts.append(formatBytes(doneBytes)) }
        if failed > 0 { parts.append(UIText.Inspector.Backup.failedCount(failed)) }
        if wasStopped { parts.append(UIText.Inspector.Backup.wasStopped) }
        return parts.joined(separator: UIText.Shared.factsSeparator)
    }
}

extension UInt64 {
    fileprivate func addingClamped(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}
