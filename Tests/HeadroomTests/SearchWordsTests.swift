import XCTest

@testable import Headroom

/// Several words, in any order, in the name or the folders above it; quotes for an exact piece; `.mp4` for how a name
/// ends. And the first of what was found in each order, and how much it all takes.
final class SearchWordsTests: XCTestCase {
    private let gb: UInt64 = 1_000_000_000

    private func disk() -> FakeDisk {
        let d = FakeDisk()
        d.file("/Volumes/Fake/TV/Breaking Bad/Season 2/S02E03 - Title.mkv", 2 * gb, modTime: 100)
        d.file("/Volumes/Fake/TV/Breaking Bad/Season 2/Breaking.Bad.S02E04.1080p.mkv", 3 * gb, modTime: 200)
        d.file("/Volumes/Fake/TV/Breaking Bad/Season 2/S02E03 - Title.srt", 2_000_000, modTime: 100)
        d.file("/Volumes/Fake/Movies/Badlands (1973)/Badlands.mp4", 4 * gb, modTime: 50)
        d.file("/Volumes/Fake/Movies/Movies Trailer.mp4", 1 * gb, modTime: 400)
        d.file("/Volumes/Fake/Movies/Other/clip.mp4.part", 1 * gb, modTime: 300)
        d.file("/Volumes/Fake/Movies/Other/Clip.MP4", 5_000_000, modTime: 500)
        d.file("/Volumes/Fake/Tools/MP4Box", 9_000_000, modTime: 10)
        d.file("/Volumes/Fake/Code/app.js", 2_000_000, modTime: 10)
        d.file("/Volumes/Fake/Code/data.json", 3_000_000, modTime: 10)
        d.file("/Volumes/Fake/Code/.DS_Store", 1_500_000, modTime: 10)
        d.file("/Volumes/Fake/Code/Archive.tar.gz", 6_000_000, modTime: 10)
        d.finish()
        return d
    }

    private func names(_ text: String, _ d: FakeDisk, within folder: UInt32 = 0) -> Set<String> {
        Set(Search.run(text, in: d.tree, within: folder).map { d.tree.name($0) })
    }

    // MARK: Reading what was typed

    func testWordsQuotesAndEndingsAreReadOnce() {
        XCTAssertEqual(SearchQuery("bad  S02").words, ["bad", "s02"])
        XCTAssertEqual(SearchQuery("e03 \"Breaking Bad\"").words, ["breaking bad", "e03"], "longest first")
        XCTAssertEqual(SearchQuery("“Breaking Bad” e03").words, ["breaking bad", "e03"], "curly quotes too")
        XCTAssertEqual(SearchQuery("\"breaking ba").words, ["breaking ba"], "a quote not closed yet runs to the end")
        XCTAssertEqual(SearchQuery(".mp4 .MKV bad").endings, [".mp4", ".mkv"])
        XCTAssertEqual(SearchQuery(".mp4 .MKV bad").words, ["bad"])
        XCTAssertEqual(SearchQuery("\".mp4\"").words, [".mp4"], "in quotes it's text")
        XCTAssertTrue(SearchQuery("bad .").endings.isEmpty, "a lone dot is an ending still being typed")
        XCTAssertTrue(SearchQuery("..").isEmpty)
        XCTAssertTrue(SearchQuery("\"\"").isEmpty)
        XCTAssertEqual(SearchQuery("bad BAD Bad").words, ["bad"])
        XCTAssertEqual(SearchQuery((1...30).map { "w\($0)" }.joined(separator: " ")).words.count, SearchQuery.most)
        XCTAssertTrue(SearchQuery("bad").isOneWord)
        XCTAssertTrue(SearchQuery("\"breaking bad\"").isOneWord, "Find Others Named stays one exact piece")
        XCTAssertFalse(SearchQuery(".mp4").isOneWord)
    }

    // MARK: The rules

    func testWordsAreFoundInTheNameOrTheFoldersAboveIt() {
        let d = disk()
        XCTAssertEqual(names("breaking e03", d), ["S02E03 - Title.mkv", "S02E03 - Title.srt"])
        XCTAssertEqual(names("e03 BREAKING", d), names("breaking e03", d), "in any order")
        XCTAssertEqual(names("bad s02e04", d), ["Breaking.Bad.S02E04.1080p.mkv"])
        XCTAssertEqual(names("season e04 1080", d), ["Breaking.Bad.S02E04.1080p.mkv"])
    }

    func testAWordInAFoldersNameDoesntListAllOfIt() {
        let d = disk()
        // Only what holds a word in its own name: not everything inside Movies.
        XCTAssertEqual(names("movies", d), ["Movies", "Movies Trailer.mp4"])
        XCTAssertEqual(names("season", d), ["Season 2"])
        XCTAssertEqual(names("movies other", d), ["Other"])
    }

    func testQuotesKeepAPieceWhole() {
        let d = disk()
        XCTAssertEqual(names("\"breaking bad\"", d), ["Breaking Bad"])
        XCTAssertEqual(names("breaking bad", d), ["Breaking Bad", "Breaking.Bad.S02E04.1080p.mkv"])
    }

    func testADotFirstIsHowTheNameEnds() {
        let d = disk()
        XCTAssertEqual(names(".mp4", d), ["Badlands.mp4", "Movies Trailer.mp4", "Clip.MP4"])
        XCTAssertEqual(names(".js", d), ["app.js"], "not .json")
        XCTAssertEqual(names(".gz", d), ["Archive.tar.gz"])
        XCTAssertEqual(names(".tar.gz", d), ["Archive.tar.gz"])
        XCTAssertEqual(names(".DS_Store", d), [".DS_Store"])
        XCTAssertEqual(
            names(".mp4 .mkv", d), ["Badlands.mp4", "Movies Trailer.mp4", "Clip.MP4", "S02E03 - Title.mkv", "Breaking.Bad.S02E04.1080p.mkv"])
        XCTAssertEqual(names(".mp4 badlands", d), ["Badlands.mp4"])
        XCTAssertEqual(names(".mp4 movies", d), ["Badlands.mp4", "Movies Trailer.mp4", "Clip.MP4"], "the folder above holds the word")
        XCTAssertEqual(names("mp4", d), ["Badlands.mp4", "Movies Trailer.mp4", "Clip.MP4", "clip.mp4.part", "MP4Box"], "without the dot, as before")
        XCTAssertEqual(names("\".mp4\"", d), ["Badlands.mp4", "Movies Trailer.mp4", "Clip.MP4", "clip.mp4.part"])
    }

    func testOnlyInTheFolderInView() {
        let d = disk()
        XCTAssertEqual(names(".mp4", d, within: d.node("/Volumes/Fake/Movies/Other")), ["Clip.MP4"])
        XCTAssertEqual(names("bad e03", d, within: d.node("/Volumes/Fake/TV")), ["S02E03 - Title.mkv", "S02E03 - Title.srt"])
    }

    /// Every rule, checked against working each name out the slow way, on a disk of names made of a few letters, so
    /// words turn up in names and in folders in every combination.
    func testTheSearchFindsWhatCheckingEveryNameFinds() {
        var seed: UInt64 = 11
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        let letters = ["a", "B", "c", ".", " ", "ø", "x"]
        func word(_ most: Int) -> String { (0...next(most)).map { _ in letters[next(letters.count)] }.joined() }
        let d = FakeDisk()
        var made = Set<String>()
        for _ in 0..<400 {
            // Folders start with d and files with f, so a file's path is never a folder's.
            let folders = (0...next(3)).map { _ in "d" + word(4) }.joined(separator: "/")
            let path = "/Volumes/Fake/" + folders + "/f" + word(6) + [".mp4", ".mkv", ".ac", ""][next(4)]
            if made.insert(path).inserted { d.file(path, UInt64(1_000_000 + next(1000))) }
        }
        d.finish()
        let texts = [
            "a", "b c", "ac a", ".mp4", ".mp4 a", ".mp4 .mkv", ".ac", ".c", "ø", "ø a", "a ø .mkv", "\"a b\"", "\"a b\" c", "x a b",
            ".mkv \"c x\"", "a b c x", "B A",
        ]
        var listed = 0
        for text in texts {
            let expected = SearchOracle.onMap(text, in: d.tree)
            XCTAssertEqual(Set(Search.run(text, in: d.tree)), expected, text)
            listed += expected.count
        }
        // Words in folders only, with the name holding one: the case that has to be found through folders.
        let throughFolders = SearchOracle.onMap("b c", in: d.tree).filter { node in
            !SearchOracle.holds(SearchOracle.rawName(node, in: d.tree), "b") || !SearchOracle.holds(SearchOracle.rawName(node, in: d.tree), "c")
        }
        XCTAssertGreaterThan(throughFolders.count, 5)
        XCTAssertGreaterThan(listed, 500)
        // Inside a folder, too.
        let folders = (1..<d.tree.count).map(UInt32.init).filter { d.tree.nodes[Int($0)].has(NodeFlag.directory) }.prefix(20)
        for folder in folders {
            for text in ["a b", ".mp4", "c .mkv"] {
                XCTAssertEqual(Set(Search.run(text, in: d.tree, within: folder)), SearchOracle.onMap(text, in: d.tree, within: folder), text)
            }
        }
    }

    // MARK: Typing on

    /// Typing on looks only among what the last search found when that's sure to hold everything: it has to come out with
    /// what searching everything does, and when it isn't sure, it searches everything.
    func testTypingOnFindsWhatSearchingEverythingFinds() {
        let d = disk()
        let typed = [
            "br", "bre", "breaking", "breaking e", "breaking e0", "breaking e03", "bad", "bad s0", "bad s02", ".m", ".mp", ".mp4", ".mp4 b",
            ".mp4 ba", ".mp4 bad", "\"breaking b", "\"breaking bad\"",
        ]
        var earlier: (SearchQuery, [UInt32])?
        for text in typed {
            let query = SearchQuery(text)
            let full = Search.run(query, in: d.tree)
            if let earlier, query.narrows(from: earlier.0) {
                let narrowed = Search.narrow(earlier.1, to: query, in: d.tree)
                XCTAssertEqual(narrowed, full, text)
                XCTAssertTrue(Set(full).isSubset(of: Set(earlier.1)), "\(text) narrows what was found, so it can only find less")
            }
            earlier = (query, full)
        }
        // A word more can find what the last search couldn't: S02E03 is in Breaking Bad, but doesn't say bad.
        XCTAssertFalse(SearchQuery("bad s02").narrows(from: SearchQuery("bad")))
        XCTAssertTrue(SearchQuery("bad s02").narrows(from: SearchQuery("bad s0")))
        XCTAssertTrue(SearchQuery(".mp4 bad").narrows(from: SearchQuery(".mp4")), "an ending was all the name had to have")
        XCTAssertFalse(SearchQuery(".mp4").narrows(from: SearchQuery(".mp")), "endings have to be the same")
        XCTAssertFalse(SearchQuery("bad").narrows(from: SearchQuery("bad s02")))
        XCTAssertFalse(SearchQuery("blå").narrows(from: SearchQuery("bla")), "å can be one letter, with no a in its bytes")
    }

    // MARK: What's listed

    func testTheFirstInEachOrder() {
        let d = disk()
        let found = Search.run(".mp4 .mkv .srt", in: d.tree)
        XCTAssertEqual(found.map { d.tree.name($0) }.prefix(2), ["Badlands.mp4", "Breaking.Bad.S02E04.1080p.mkv"], "biggest first, as found")
        XCTAssertEqual(Search.first(2, of: found, by: .size, in: d.tree), Array(found.prefix(2)))
        // Newest first, however small: the 5 MB clip is the newest.
        XCTAssertEqual(Search.first(2, of: found, by: .date, in: d.tree).map { d.tree.name($0) }, ["Clip.MP4", "Movies Trailer.mp4"])
        XCTAssertEqual(Search.first(2, of: found, by: .name, in: d.tree).map { d.tree.name($0) }, ["Badlands.mp4", "Breaking.Bad.S02E04.1080p.mkv"])
        XCTAssertEqual(
            Search.first(10, of: found, by: .name, in: d.tree), d.tree.ordered(found, by: .name), "fewer than asked for: all of them, in order")
        XCTAssertEqual(Search.first(10, of: found, by: .date, in: d.tree), d.tree.ordered(found, by: .date))
        // Many, kept a few at a time on the way, come out as sorting them all would.
        let many = Search.run("a", in: d.tree)
        for order in [SortBy.name, .date] {
            XCTAssertEqual(Search.first(3, of: many, by: order, in: d.tree), Array(d.tree.ordered(many, by: order).prefix(3)), "\(order)")
        }
    }

    func testFirstWithNoRequestedResultsIsEmpty() {
        let d = disk()
        let found = Search.run("a", in: d.tree)
        XCTAssertEqual(Search.first(0, of: found, by: .name, in: d.tree), [])
        XCTAssertEqual(Search.first(-1, of: found, by: .size, in: d.tree), [])
    }

    func testWhatItTakesCountsAFolderAndWhatsInItOnce() {
        let d = disk()
        // Breaking Bad, and an episode inside it.
        let found = Search.run("breaking", in: d.tree)
        XCTAssertEqual(Set(found.map { d.tree.name($0) }), ["Breaking Bad", "Breaking.Bad.S02E04.1080p.mkv"])
        XCTAssertEqual(Search.bytes(of: found, in: d.tree), d.tree.totals[Int(d.node("/Volumes/Fake/TV/Breaking Bad"))])
    }
}
