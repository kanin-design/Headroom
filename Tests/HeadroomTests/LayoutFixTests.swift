import AVFoundation
import SwiftUI
import XCTest

@testable import Headroom

/// The shared kit, the card and the small windows: how they're laid out and how they behave, drawn or worked out here.
final class LayoutFixTests: XCTestCase {
    // MARK: Drawing a view

    /// The columns of a drawn view where a colour is, as the first and the last, or nil where it isn't at all.
    @MainActor
    private func columns<V: View>(of view: V, where isColour: (UInt8, UInt8, UInt8) -> Bool) throws -> (first: Int, last: Int)? {
        let found = try pixels(of: view, where: isColour)
        guard let first = found.map(\.x).min(), let last = found.map(\.x).max() else { return nil }
        return (first, last)
    }

    /// Where in a drawn view a colour is, pixel by pixel.
    @MainActor
    private func pixels<V: View>(of view: V, where isColour: (UInt8, UInt8, UInt8) -> Bool) throws -> [(x: Int, y: Int)] {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage, "the view should draw")
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var found: [(x: Int, y: Int)] = []
        for x in 0..<width {
            for y in 0..<height {
                let at = (y * width + x) * 4
                if isColour(pixels[at], pixels[at + 1], pixels[at + 2]) { found.append((x, y)) }
            }
        }
        return found
    }

    private static func isRed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { r > 180 && g < 80 && b < 80 }

    // MARK: The card's pictures

    @MainActor
    func testAWidePictureStaysInsideItsCell() throws {
        // Three cells 100 points wide, as a grid's columns are, with a red picture three times as wide as it's tall in the
        // middle one: drawn to fill its cell, it's cut at the cell's edges, and the cells beside it stay as they were.
        let wide = NSImage(size: NSSize(width: 300, height: 100), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let row = HStack(spacing: 6) {
            LookPictureCell(picture: nil, height: 50).frame(width: 100)
            LookPictureCell(picture: wide, height: 50).frame(width: 100)
            LookPictureCell(picture: nil, height: 50).frame(width: 100)
        }
        .frame(width: 312, height: 50)
        let red = try XCTUnwrap(try columns(of: row, where: Self.isRed), "the picture should be drawn")
        XCTAssertGreaterThanOrEqual(red.first, 106, "nothing of it over the cell on its left")
        XCTAssertLessThanOrEqual(red.last, 205, "nothing of it over the cell on its right")
        XCTAssertLessThanOrEqual(red.first, 108, "and it fills its own cell")
        XCTAssertGreaterThanOrEqual(red.last, 203)
    }

    // MARK: A film's shape

    /// A short film of `width` × `height` pixels, each pixel `across` wide for every `down` high, written here.
    private func film(width: Int, height: Int, across: Int, down: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoPixelAspectRatioKey: [
                    AVVideoPixelAspectRatioHorizontalSpacingKey: across, AVVideoPixelAspectRatioVerticalSpacingKey: down,
                ],
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<5 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 25)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(writer.error.map(String.init(describing:)) ?? "")")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAFilmWithPixelsWiderThanTallIsShownInItsOwnShape() async throws {
        // 1440 × 1080 pixels, each a third wider than it's tall: shown 16:9, as a television shows it.
        let found = await LookMedia.read(try await film(width: 1440, height: 1080, across: 4, down: 3))
        let media = try XCTUnwrap(found)
        XCTAssertEqual(media.aspect, 16.0 / 9.0, accuracy: 0.01, "the window takes the shape it's shown in, with no bands")
        XCTAssertTrue(media.text.contains("1440 × 1080"), "and says how many pixels it has: \(media.text)")
    }

    func testAFilmWithSquarePixelsIsShownAsItsPixels() async throws {
        let found = await LookMedia.read(try await film(width: 1280, height: 720, across: 1, down: 1))
        let media = try XCTUnwrap(found)
        XCTAssertEqual(media.aspect, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertTrue(media.text.contains("1280 × 720"), media.text)
    }

    // MARK: Bars and spinners

    @MainActor
    func testABarWithNothingDoneDrawsNothing() throws {
        let isBlue: (UInt8, UInt8, UInt8) -> Bool = { r, g, b in b > 150 && r < 120 }
        XCTAssertNil(try columns(of: ThinBar(fraction: 0, tint: .blue).frame(width: 200), where: isBlue), "no dot at 0%")
        XCTAssertNil(try columns(of: ThinBar(fraction: -1, tint: .blue).frame(width: 200), where: isBlue))
        let half = try XCTUnwrap(try columns(of: ThinBar(fraction: 0.5, tint: .blue).frame(width: 200), where: isBlue))
        XCTAssertEqual(half.last - half.first + 1, 100, accuracy: 2, "half of it at 50%")
        let little = try XCTUnwrap(try columns(of: ThinBar(fraction: 0.001, tint: .blue).frame(width: 200), where: isBlue))
        XCTAssertGreaterThanOrEqual(little.last - little.first + 1, 4, "a little is still shown, a round end's width")
    }

    func testASpinnerIsWhereTheClockSays() {
        // Nothing is kept that could stop it: the same moment is the same place, and it goes round once a period.
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertEqual(Spinner.turn(at: start, every: 0.9), Spinner.turn(at: start.addingTimeInterval(0.9), every: 0.9), accuracy: 1e-9)
        XCTAssertEqual(
            Spinner.turn(at: start.addingTimeInterval(0.45), every: 0.9) - Spinner.turn(at: start, every: 0.9), 0.5, accuracy: 1e-6)
        for step in 0..<20 {
            let turn = Spinner.turn(at: start.addingTimeInterval(Double(step) * 0.13), every: 1.1)
            XCTAssertTrue((0..<1).contains(turn))
        }
    }

    @MainActor
    func testASpinnerDrawnAtTwoMomentsIsTurnedApart() async throws {
        // Drawn as it is, a third of a turn apart: its arc is somewhere else, with nothing started or kept between the two.
        func middle() throws -> CGPoint {
            let arc = try pixels(of: Spinner(size: 60, tint: .red), where: Self.isRed)
            XCTAssertFalse(arc.isEmpty, "the arc should be drawn")
            return CGPoint(
                x: Double(arc.map(\.x).reduce(0, +)) / Double(max(arc.count, 1)), y: Double(arc.map(\.y).reduce(0, +)) / Double(max(arc.count, 1)))
        }
        let first = try middle()
        try await Task.sleep(for: .milliseconds(300))
        let second = try middle()
        XCTAssertGreaterThan(hypot(first.x - second.x, first.y - second.y), 10, "the arc moved round: \(first) then \(second)")
    }

    // MARK: Lists of folders

    private struct File: Identifiable {
        let id: Int
    }

    func testAFolderStaysAsYouLeftIt() {
        let quiet = FolderGroup(folder: "/a", items: [File(id: 1)], trailing: "")
        var flagged = quiet
        flagged.isFlagged = true
        // Untouched: open while the list is short, or where a file needs a look.
        XCTAssertTrue(quiet.isOpen(chosen: nil, openAtFirst: true))
        XCTAssertFalse(quiet.isOpen(chosen: nil, openAtFirst: false))
        XCTAssertTrue(flagged.isOpen(chosen: nil, openAtFirst: false))
        // Opened by hand in a short list, it stays open when the list grows past ten files.
        XCTAssertTrue(quiet.isOpen(chosen: true, openAtFirst: false))
        // Shut by hand in a short list, it stays shut when it grows.
        XCTAssertFalse(quiet.isOpen(chosen: false, openAtFirst: false))
        // Opened by hand, it stays open when a file in it fails.
        XCTAssertTrue(flagged.isOpen(chosen: true, openAtFirst: false))
        // Shut by hand, a failure doesn't open it again behind your back.
        XCTAssertFalse(flagged.isOpen(chosen: false, openAtFirst: true))
    }

    // MARK: The update window

    func testADownloadsProgressIsTheSameKindOfState() throws {
        let release = Updater.Release(
            version: [2, 0], stage: nil, notes: "", download: try XCTUnwrap(URL(string: "https://example.com/a.dmg")), size: 100,
            page: try XCTUnwrap(URL(string: "https://example.com")))
        XCTAssertEqual(Updater.State.downloading(release, received: 10).kind, Updater.State.downloading(release, received: 20).kind)
        XCTAssertNotEqual(Updater.State.downloading(release, received: 100).kind, Updater.State.installing(release).kind)
        XCTAssertEqual(Updater.State.idle.kind, Updater.State.checking.kind, "both say it's checking")
    }

    // MARK: Pointing in the card

    @MainActor
    func testLeavingARowAfterTheNextHasLitLeavesTheNextLit() {
        let pointing = LookPointing()
        XCTAssertEqual(pointing.hover(1, inside: true), .on(1))
        // The next row says the pointer is in before the last says it's out.
        XCTAssertEqual(pointing.hover(2, inside: true), .on(2))
        XCTAssertNil(pointing.hover(1, inside: false), "leaving a row that's no longer lit tells the ring nothing")
        XCTAssertEqual(pointing.lit, 2)
        XCTAssertEqual(pointing.hover(2, inside: false), .off, "leaving the lit one puts the light out")
        XCTAssertNil(pointing.lit)
    }
}
