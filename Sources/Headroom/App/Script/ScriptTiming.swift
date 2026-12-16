import AppKit
import Foundation
@_spi(Diagnostics) import SunburstKit
import SwiftUI

extension ScriptRunner {
    /// When the director's clock started, for `at`.
    private static var clockStart = 0.0

    /// Waiting, the clock, and the end of a run.
    enum TimingStep: String, CaseIterable {
        case wait, clock, at, scanned, launch, rescan, cpu, mark, report, quit
    }

    static func runTimingStep(_ command: TimingStep, _ argument: String, _ model: AppModel) async {
        switch command {
        case .wait:
            guard let seconds = seconds(argument.isEmpty ? "1" : argument, for: "wait") else { return }
            try? await Task.sleep(for: .seconds(seconds))
        case .clock:
            // A director's clock starts here: `at` counts from this moment, on the clock every process shares.
            clockStart = ProcessInfo.processInfo.systemUptime
            print(String(format: "clock at %.4f", clockStart))
        case .at:
            // at 3.25: wait until 3.25 s after `clock`. A step that's late runs at once, so lateness never adds up.
            guard let at = seconds(argument.isEmpty ? "0" : argument, for: "at") else { return }
            let wait = clockStart + at - ProcessInfo.processInfo.systemUptime
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        case .scanned:
            // Nothing reading the disk and nothing on screen after 30 s means the window never opened, and nothing ever will.
            let started = Date()
            while model.isScanning || model.tree == nil || model.mapsOnTheirWay > 0 {
                if model.tree == nil, !model.isScanning, Date().timeIntervalSince(started) > 30 {
                    print("scanned: nothing is reading the disk after 30 s, and \(NSApp.windows.filter(\.isVisible).count) windows are open")
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(400))
        case .launch:
            // How the first look came together: when the scan began, counted from when the app started, then from that
            // moment the first picture with the disk's numbers, when half the disk's used bytes were placed, how much was
            // placed one second in, and when everything was read. With a saved scan, the first picture is that scan and the
            // rest is its refresh. For the benchmarks: run it first. A second line says when the scan was really started,
            // which is before this step can first look.
            let since = processStarted()
            var began: Double?, first: Double?, half: Double?, atOne: Double?
            var now = Date().timeIntervalSince(since)
            while now < 180 {
                now = Date().timeIntervalSince(since)
                if began == nil, model.isScanning { began = now }
                if let tree = model.tree {
                    if first == nil { first = now }
                    let used = Double(tree.totals[0] &- tree.totals[Int(tree.free)])
                    let unread = tree.isPartial ? Double(tree.totals[Int(tree.hidden)]) : 0
                    let placed = used > 0 ? 1 - unread / used : 0
                    let scanning = now - (began ?? now)
                    if half == nil, began != nil, placed >= 0.5 { half = scanning }
                    if atOne == nil, began != nil, scanning >= 1 { atOne = placed }
                }
                if model.tree != nil, !model.isScanning, model.mapsOnTheirWay == 0 { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            let start = began ?? 0
            print(
                String(
                    format:
                        "launch scan began %.0f ms in, first picture %.0f ms in; from the scan's start: half placed %.2f s, placed at 1 s %.0f%%, everything read %.2f s",
                    start * 1000, (first ?? -1) * 1000, half ?? -1, (atOne ?? 1) * 100, now - start))
            // The scan began before this step first looked: steps only run once the window has been laid out. When it was
            // really started, and the same times counted from then.
            if let really = model.firstScanBegan.map({ $0.timeIntervalSince(since) }), let began {
                let late = began - really
                print(
                    String(
                        format:
                            "launch really: the scan was started %.0f ms in, %.0f ms before this step first looked; from then: half placed %.2f s, everything read %.2f s",
                        really * 1000, late * 1000, half.map { $0 + late } ?? -1, now - really))
            }
        case .rescan:
            // ⌘R: everything read again at full power, timed to the new map being in place.
            let began = ProcessInfo.processInfo.systemUptime
            model.scan(hurry: true)
            try? await Task.sleep(for: .milliseconds(100))
            while model.isScanning || model.mapsOnTheirWay > 0 { try? await Task.sleep(for: .milliseconds(20)) }
            print(String(format: "rescan %.2f s", ProcessInfo.processInfo.systemUptime - began))
        case .cpu:
            // cpu 5: how much of one core the app used over that many seconds, asked to do nothing.
            guard let seconds = seconds(argument.isEmpty ? "5" : argument, for: "cpu") else { return }
            func used() -> Double {
                var u = rusage()
                getrusage(RUSAGE_SELF, &u)
                return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
            }
            let before = used()
            try? await Task.sleep(for: .seconds(seconds))
            print(String(format: "cpu over %.0f s: %.2f%% of a core", seconds, (used() - before) / seconds * 100))
        case .mark:
            // mark name: a moment another program can wait for and line up with, on the clock every process shares.
            print(String(format: "mark %@ at %.4f", argument, ProcessInfo.processInfo.systemUptime))
        case .report:
            report(model)
        case .quit:
            fflush(stdout)
            // As the Quit menu does it, so a quit that waits for a clean works here too.
            NSApp.terminateSoon()
        }
    }

    /// When this process started, as the kernel has it.
    private static func processStarted() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let t = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6)
    }

    static func report(_ model: AppModel) {
        guard let tree = model.tree else {
            print(
                "no tree: disk \(model.volume?.mountPath ?? "none") of \(model.volumes.count), full access \(model.hasFullAccess), scanning \(model.isScanning)"
            )
            return
        }
        print(String(format: "scan %.2fs, %d files, %d nodes, %d link records", tree.scanSeconds, tree.totalFiles[0], tree.count, tree.links.count))
        if tree.isPartial { print("still reading \(formatBytes(tree.totals[Int(tree.hidden)])), \(model.scanFiles) files so far") }
        print(
            String(
                format: "pieces %d, labels %d, last scan loaded in %.1f ms", model.engine.layout.pieces.count, model.chart.labels.count,
                model.cacheLoadMilliseconds))
        print(
            "last scan \(model.lastScanNote); read in full \(Int(Date().timeIntervalSince(tree.fullReadAt))) s ago, journal \(tree.journal == nil ? "none" : "kept"), whole \(tree.isWhole)"
        )
        print(
            "focus \(model.displayName(model.focus)), planned \(model.plan.count), you'd get back \(formatBytes(model.planNumbers.total)), message: \(model.message ?? "none")"
        )
        print("plan:")
        for item in model.plan.items {
            let check = model.checks[item.id]
            print(
                "  \(item.title) — \(formatBytes(model.planNumbers.byItem[item.id] ?? 0)) step=\(item.step) paths=\(item.paths.count) excluded=\(item.excluded.count) problems=\(check?.problems.map(\.text) ?? [])"
            )
        }
        if let after = model.afterClean {
            print("after clean: \(formatBytes(after.bytes)) in the Trash, \(after.things.count) things, failed \(after.failed), state \(after.state)")
        }
        print("disks: \(model.otherDisks(for: "/").map { "\($0.name) \($0.isPluggedIn ? "plugged in" : "away")" })")
        print(
            "kept: \(model.plan.kept.map(\.title))  other copies: \(model.otherCopies.map { "\($0.key) → \($0.value.title) \(formatBytes($0.value.bytes))" })"
        )
        var denied = 0
        for i in 0..<tree.count where tree.nodes[i].has(NodeFlag.denied) { denied += 1 }
        print(
            "folders that wouldn't open: \(denied), of \(tree.count) nodes, \(tree.totalFiles[0]) files, hidden \(formatBytes(tree.totals[Int(tree.hidden)]))"
        )
        print(
            "boxes: "
                + model.boxes.map { "\($0.title) \(formatBytes($0.bytes)) [\($0.rows.count)] \(model.rowStates[$0.id] ?? .none)" }.joined(
                    separator: " | "))
        print("shown \(model.shownRows.count) of \(model.suggestions.everything.count) suggestions:")
        for row in model.shownRows {
            print(
                "  [\(row.tier.title)\(row.isQuick ? " quick" : "")\(row.inUse.map { " in use: \($0)" } ?? "")] \(row.title) — \(formatBytes(row.bytes)) (paper \(formatBytes(row.paperBytes))) \(row.subtitle) action=\(row.action) tick=\(model.rowStates[row.id] ?? .none)\(row.otherCopies.isEmpty ? "" : " copies: \(row.otherCopiesTitle ?? "") \(row.otherCopiesNote ?? "")")"
            )
            for part in row.parts {
                print("      · \(part.title) — \(formatBytes(part.bytes)) \(part.subtitle)\(part.alsoTitle.map { " | " + $0 } ?? "")")
            }
        }
        print("changes (\(model.changeCaption)):")
        for row in model.changeRows.prefix(12) { print("  +\(formatBytes(UInt64(max(row.delta, 0)))) \(row.title)  \(row.subtitle)") }
        for row in model.changeShrank.prefix(12) { print("  -\(formatBytes(UInt64(max(-row.delta, 0)))) \(row.title)  \(row.subtitle)") }
    }
}
