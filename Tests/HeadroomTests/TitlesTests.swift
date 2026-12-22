import XCTest

@testable import Headroom

final class TitlesTests: XCTestCase {
    func testGeneralFolders() {
        for name in ["Downloads", "Torrents", "TV", "Movies", "media"] { XCTAssertTrue(Titles.isGeneralFolder(name), name) }
        for name in ["Quiet Harbour", "Big.Show.S01"] { XCTAssertFalse(Titles.isGeneralFolder(name), name) }
    }

    func testFrames() {
        for name in ["shot_00123.png", "frame0001.exr", "12.jpg"] { XCTAssertTrue(Titles.isNumberedFrame(name), name) }
        for name in [
            "cover.png", "shot_1.png", "final-v2a.png", "IMG_0001.JPG", "DSC01234.ARW", "PXL_20260101_123456.jpg", "GOPR0012.MP4",
            "Screenshot 2026-01-01 at 12.00.00.png",
        ] {
            XCTAssertFalse(Titles.isNumberedFrame(name), name)
        }
    }

    func testTransmissionRecord() throws {
        let raw = "d8:activity-date" + "i1793682221e" + "11:destination" + "31:/Users/someone/Downloads/Torrent".dropLast(0) + "e"
        _ = raw
        let text = "d9:done-datei1793682221e11:destination6:/a/b/c4:name5:Thing6:pausedi0e5:peersl2:abee"
        let value = try XCTUnwrap(Bencode.parse(Data(text.utf8))?.dict)
        XCTAssertEqual(value["done-date"]?.int, 1_793_682_221)
        XCTAssertEqual(value["destination"]?.string, "/a/b/c")
        XCTAssertEqual(value["name"]?.string, "Thing")
        XCTAssertEqual(value["paused"]?.int, 0)
    }

    func testBrokenRecordsDontCrash() {
        for text in ["", "d", "i12", "5:ab", "d3:ke", "l", "d1:ai1e", "99999999999999999999:x"] {
            _ = Bencode.parse(Data(text.utf8))
        }
    }

    func testSteamManifest() {
        let text =
            "\"AppState\"\n{\n\t\"appid\"\t\t\"1332010\"\n\t\"name\"\t\t\"Stray\"\n\t\"SizeOnDisk\"\t\t\"8367235193\"\n\t\"LastPlayed\"\t\t\"1788276879\"\n}\n"
        let values = SteamText.values(text)
        XCTAssertEqual(values["name"], "Stray")
        XCTAssertEqual(values["SizeOnDisk"], "8367235193")
        XCTAssertEqual(values["LastPlayed"], "1788276879")
    }
}
