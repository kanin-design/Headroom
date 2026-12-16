import CryptoKit
import Metal
import XCTest

@testable @_spi(Diagnostics) import SunburstKit

final class RingTargetsTests: XCTestCase {
    func testGlowCanBeSwitchedAndRestoredAfterTheSystemTakesTheTextures() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no GPU here") }
        try XCTSkipUnless(device.hasUnifiedMemory, "reads the completed texture from shared memory")
        let renderer = try XCTUnwrap(SunburstRenderer(device: device))
        let arc = SIMD4<Float>(0.1, 2.5, 0.4, 0.9)
        let red = SIMD4<Float>(1, 0, 0, 1)
        renderer.setInstances([SegmentGPU(from: arc, to: arc, colorFrom: red, colorTo: red, params: .zero)])
        renderer.writeEmphasis([1], tintShares: [1])

        func draw(_ glow: Float, width: Int = 400) throws -> Data {
            let height = 384
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: SunburstRenderer.outputFormat, width: width, height: height, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = .shared
            let target = try XCTUnwrap(device.makeTexture(descriptor: d))
            var u = UniformsGPU()
            u.viewport = SIMD2(Float(width), Float(height))
            u.center = u.viewport / 2
            u.radius = 170
            u.bloom = glow
            u.scale = 1
            let commands = try XCTUnwrap(renderer.commandQueue.makeCommandBuffer())
            renderer.encode(into: commands, target: target, uniforms: u)
            commands.commit()
            commands.waitUntilCompleted()
            XCTAssertEqual(commands.status, .completed, "\(String(describing: commands.error))")
            let row = width * 4 * MemoryLayout<Float16>.stride
            var pixels = Data(count: height * row)
            try pixels.withUnsafeMutableBytes { bytes in
                target.getBytes(try XCTUnwrap(bytes.baseAddress), bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            if ProcessInfo.processInfo.environment["BENCH"] != nil {
                print("FRAME \(width) \(glow) \(SHA256.hash(data: pixels)) \(renderer.allocations())")
            }
            return pixels
        }

        let bright = try draw(1)
        let off = try draw(0)
        XCTAssertFalse(bright == off)
        renderer.rest()
        renderer.loseTargets()
        XCTAssertTrue(try draw(0) == off)
        _ = try draw(0.1, width: 509)
        XCTAssertTrue(try draw(1) == bright)
        renderer.rest()
        renderer.loseTargets()
        XCTAssertTrue(try draw(1) == bright)
        XCTAssertTrue(try draw(0) == off)
    }

    func testOnlyGlowNeedsTheBlurLevels() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no GPU here") }
        let off = try XCTUnwrap(RingTargets(device: device, format: .rgba16Float, width: 512, height: 320, glowing: false))
        XCTAssertTrue(off.levels.isEmpty)
        XCTAssertTrue(off.nearGlow === off.pieces)
        XCTAssertTrue(off.farGlow === off.pieces)
        if device.supportsFamily(.apple1) { XCTAssertEqual(off.glow.storageMode, .memoryless) }
        let on = try XCTUnwrap(RingTargets(device: device, format: .rgba16Float, width: 512, height: 320, glowing: true, reusing: off.pieces))
        XCTAssertEqual(on.levels.map(\.width), [256, 128, 64, 32, 16, 8])
        XCTAssertTrue(on.pieces === off.pieces)
        let resized = try XCTUnwrap(RingTargets(device: device, format: .rgba16Float, width: 511, height: 320, glowing: false, reusing: on.pieces))
        XCTAssertFalse(resized.pieces === on.pieces)
        XCTAssertEqual(resized.pieces.width, 511)
        XCTAssertTrue(on.nearGlow === on.levels[1])
        XCTAssertTrue(on.farGlow === on.levels[4])
    }
}
