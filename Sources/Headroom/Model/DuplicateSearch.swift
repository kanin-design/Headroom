import Foundation
import Synchronization

/// A single visit to Copies. Remembered groups can be displayed straight away. Only the other groups need I/O.
struct DuplicateSearch: Sendable {
    let aliases: [Aliases.Found]
    private(set) var known: [Duplicates.Found] = []
    private(set) var unread: [Duplicates.Work] = []
    private(set) var remembered = 0
    private(set) var paths: Set<String> = []

    init?(tree: DiskTree, rules: RuleBook, memory: DuplicateMemory, aliases: [Aliases.Found], stop: LockedFlag) {
        self.aliases = aliases
        for work in Duplicates.work(in: tree, rules: rules, stop: stop) {
            guard !stop.value else { return nil }
            for file in work.files { paths.insert(file.path) }
            if let found = memory.recall(work) {
                known += found
                remembered += 1
            } else {
                unread.append(work)
            }
        }
        if stop.value { return nil }
    }

    struct Update: Sendable {
        let sets: [Duplicates.Found]
        let bytes: UInt64
        let groups: Int
        let done: Bool
    }

    /// Progress is sampled a few times a second. Completion wakes the consumer immediately, even for very short reads.
    /// A slow redraw can drop intermediate samples but will always see the final one.
    func read(threads: Int, memory: DuplicateMemory, stop: LockedFlag) -> AsyncStream<Update> {
        let work = unread
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let progress = Duplicates.Progress(groupsTotal: work.count)
            let sets = Mutex<[Duplicates.Found]>([])
            @Sendable func send(done: Bool) {
                continuation.yield(
                    Update(
                        sets: sets.withLock { $0 }, bytes: progress.bytesRead.load(ordering: .relaxed),
                        groups: progress.groupsDone.load(ordering: .relaxed), done: done))
            }
            let timer = Task.detached(priority: .utility) {
                var looks = 0
                while !Task.isCancelled && !stop.value {
                    do { try await Task.sleep(for: .milliseconds(looks < 3 ? 300 : 1000)) } catch { return }
                    send(done: false)
                    looks += 1
                }
            }
            Task.detached(priority: .userInitiated) {
                Duplicates.inspect(work, threads: threads, stop: stop, progress: progress) { at, found, complete in
                    if complete { memory.note(work[at], found: found) }
                    if !found.isEmpty { sets.withLock { $0 += found } }
                }
                timer.cancel()
                await timer.value
                if !stop.value { send(done: true) }
                continuation.finish()
            }
        }
    }
}
