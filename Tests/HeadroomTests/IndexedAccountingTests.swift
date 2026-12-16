import XCTest

@testable import Headroom

/// Regression coverage for the indexed paths, with deliberately linear references kept here so the index cannot agree with
/// itself by accident.
final class IndexedAccountingTests: XCTestCase {
    private func linkedDisk(count: Int = 260) -> (FakeDisk, UInt32, UInt32) {
        let disk = FakeDisk()
        for at in 0..<count {
            disk.linked(
                "/Volumes/Fake/Inside/item-\(at)", "/Volumes/Fake/Outside/item-\(at)", UInt64(1_000 + at), kind: .other)
        }
        disk.finish()
        return (disk, disk.node("/Volumes/Fake/Inside"), disk.node("/Volumes/Fake/Outside"))
    }

    private func linearEffect(of ids: [UInt32], except excluded: [UInt32], in tree: DiskTree) -> PlanEffect {
        let set = NodeSet(ids, in: tree)
        let back = NodeSet(excluded, in: tree)
        var out = PlanEffect()
        for top in set.tops {
            var bytes = tree.totals[Int(top)]
            for x in back.tops where tree.isInside(x, top) && x != top { bytes &-= min(bytes, tree.totals[Int(x)]) }
            if back.contains(top) { bytes = 0 }
            out.perTop[top] = bytes
            out.paper &+= bytes
        }
        out.total = out.paper
        var start = 0
        while start < tree.links.count {
            var end = start + 1
            while end < tree.links.count && tree.links[end].key == tree.links[start].key { end += 1 }
            var all = true
            var countedIn: LinkRecord?
            for i in start..<end {
                if set.holds(tree.links[i]), !back.holds(tree.links[i]) {
                    if tree.links[i].counted { countedIn = tree.links[i] }
                } else {
                    all = false
                }
            }
            if let countedIn, !all, let top = set.top(containing: countedIn.file != 0 ? countedIn.file : countedIn.dir) {
                let bytes = tree.links[start].bytes
                out.total &-= min(out.total, bytes)
                out.perTop[top] = (out.perTop[top] ?? 0) &- min(out.perTop[top] ?? 0, bytes)
            }
            start = end
        }
        return out
    }

    private func assertSame(_ actual: PlanEffect, _ expected: PlanEffect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.total, expected.total, file: file, line: line)
        XCTAssertEqual(actual.paper, expected.paper, file: file, line: line)
        XCTAssertEqual(actual.perTop, expected.perTop, file: file, line: line)
    }

    func testIndexedEffectMatchesLinearForSubtreeAndFile() {
        let (disk, inside, outside) = linkedDisk()
        XCTAssertGreaterThanOrEqual(disk.tree.links.count, 512)
        let file = disk.node("/Volumes/Fake/Inside/item-37")
        for selected in [[inside], [file], [outside], [inside, outside]] {
            let fast = Accounting.otherCopies(of: selected, in: disk.tree)
            let slow = Accounting.otherCopies(of: selected, in: disk.tree, links: disk.tree.links)
            XCTAssertEqual(fast.bytes, slow.bytes)
            XCTAssertEqual(Set(fast.folders), Set(slow.folders))
        }
        assertSame(Accounting.effect(of: [inside], except: [], in: disk.tree), linearEffect(of: [inside], except: [], in: disk.tree))
        assertSame(Accounting.effect(of: [file], except: [], in: disk.tree), linearEffect(of: [file], except: [], in: disk.tree))
        assertSame(Accounting.effect(of: [inside], except: [outside], in: disk.tree), linearEffect(of: [inside], except: [outside], in: disk.tree))
    }

    func testIndexedEffectInvalidatesAfterLinkMutationAndRenumbering() {
        let (disk, inside, outside) = linkedDisk()
        _ = Accounting.effect(of: [inside], except: [], in: disk.tree)
        var changed = disk.tree.links
        changed[0].counted = false
        changed[1].counted = true
        disk.tree.links = changed
        assertSame(Accounting.effect(of: [inside], except: [], in: disk.tree), linearEffect(of: [inside], except: [], in: disk.tree))

        let anchor = disk.node("/Volumes/Fake")
        var children: [UInt32] = []
        var child = disk.tree.nodes[Int(anchor)].firstChild
        while child != 0 {
            children.append(child)
            child = disk.tree.nodes[Int(child)].nextSibling
        }
        guard let insideAt = children.firstIndex(of: inside), let outsideAt = children.firstIndex(of: outside) else {
            XCTFail("fixture folders missing")
            return
        }
        children.swapAt(insideAt, outsideAt)
        disk.tree.nodes[Int(anchor)].firstChild = children[0]
        for (at, node) in children.enumerated() { disk.tree.nodes[Int(node)].nextSibling = at + 1 < children.count ? children[at + 1] : 0 }
        disk.tree.numberSubtrees()
        assertSame(Accounting.effect(of: [inside], except: [], in: disk.tree), linearEffect(of: [inside], except: [], in: disk.tree))
    }

    func testSearchBytesUsesDisjointNestedTopsForLargeDuplicateHitList() {
        let disk = FakeDisk()
        for at in 0..<520 { disk.file("/Volumes/Fake/many/file-\(at)", UInt64(at + 1)) }
        for at in 0..<12 { disk.file("/Volumes/Fake/many/nested/file-\(at)", 10_000) }
        disk.finish()
        let many = disk.node("/Volumes/Fake/many")
        let nested = disk.node("/Volumes/Fake/many/nested")
        let outside = disk.node("/Volumes/Fake/many/file-7")
        let found = [many, nested, nested, outside] + (0..<520).map { disk.node("/Volumes/Fake/many/file-\($0)") }
        let sorted = found.sorted { disk.tree.dfsIn[Int($0)] < disk.tree.dfsIn[Int($1)] }
        var tops: [UInt32] = []
        for id in sorted where !tops.contains(where: { disk.tree.isInside(id, $0) }) { tops.append(id) }
        let expected = tops.reduce(UInt64(0)) { $0 &+ disk.tree.totals[Int($1)] }
        XCTAssertGreaterThan(found.count, 512)
        XCTAssertEqual(Search.bytes(of: found, in: disk.tree), expected)
        let stop = StopFlag()
        stop.set()
        XCTAssertEqual(Search.bytes(of: found, in: disk.tree, stop: stop), 0)
    }

    func testStoriesForSmallSubtreesAndIndividualAliasesMatchDirectWalk() {
        func stories(extra: Int) -> [LinkStory] {
            let disk = FakeDisk()
            let primary = "/Volumes/Fake/Inside/a"
            let alias = "/Volumes/Fake/Outside/a"
            disk.linked(primary, alias, 5_000_000, clone: true)
            disk.linked("/Volumes/Fake/Outside/b", "/Volumes/Fake/Inside/b", 2_000_000)
            disk.linked("/Volumes/Fake/Inside/c", "/Volumes/Fake/Inside/d", 7_000_000)
            for i in 0..<extra { disk.linked("/Volumes/Fake/A/\(i)", "/Volumes/Fake/B/\(i)", 1_000_000) }
            disk.finish()
            return [primary, alias, "/Volumes/Fake/Inside", "/Volumes/Fake/Outside"].map { Accounting.story(disk.node($0), in: disk.tree) }
        }
        XCTAssertEqual(stories(extra: 300), stories(extra: 0))
    }

    func testBackupSummaryMatchesRemovingEachSelectedFileInTurn() {
        let disk = FakeDisk()
        var items: [BackupItem] = []
        var selected: [UInt32] = []
        for index in 0..<270 {
            let first = "/Volumes/Fake/Inside/a-\(index)"
            let second = "/Volumes/Fake/Outside/a-\(index)"
            let bytes: UInt64 = index.isMultiple(of: 7) ? 999_999 : 8_000_000
            disk.linked(first, second, bytes, clone: index.isMultiple(of: 2))
            if index >= 50 { continue }
            for path in [first, second] where index % 3 == 0 || (index % 3 == 1) == (path == first) {
                items.append(BackupItem(path: path, title: path, bytes: bytes))
                selected.append(disk.node(path))
            }
        }
        disk.finish()
        let tree = disk.tree
        let unmapped = BackupItem(path: "/Volumes/Fake/another", title: "another", bytes: 4_000_000)
        items.append(unmapped)
        let all = linearEffect(of: selected, except: [], in: tree).total
        var expected = BackupSummary(files: items.count, bytes: items.reduce(0) { $0 + $1.bytes }, frees: all + unmapped.bytes)
        for (index, node) in selected.enumerated() {
            let without = linearEffect(of: selected.filter { $0 != node }, except: [], in: tree).total
            if all - min(all, without) < 1_000_000 { expected.freesNothing.insert(items[index].path) }
        }
        XCTAssertEqual(BackupSummary.calculate(items, in: tree), expected)
        XCTAssertEqual(BackupSummary.calculate(items, in: nil).frees, expected.bytes)
        XCTAssertEqual(BackupSummary.calculate([], in: tree), BackupSummary())
    }
}
