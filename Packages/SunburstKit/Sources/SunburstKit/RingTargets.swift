import Foundation
import Metal

/// The intermediate pictures for a single frame size and glow setting. A partial allocation is never
/// published. Metal commands already in flight keep their own references when a new size replaces these.
struct RingTargets {
    let pieces: MTLTexture
    let glow: MTLTexture
    let levels: [MTLTexture]

    init?(device: MTLDevice, format: MTLPixelFormat, width: Int, height: Int, glowing: Bool, reusing previous: MTLTexture? = nil) {
        func texture(_ w: Int, _ h: Int, temporary: Bool = false) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(w, 1), height: max(h, 1), mipmapped: false)
            // The segment shader always has two outputs. With Glow off the second is discarded at
            // the end of this pass. On Apple GPUs it never needs a full-size backing allocation.
            if temporary && device.supportsFamily(.apple1) {
                d.usage = .renderTarget
                d.storageMode = .memoryless
                if let tile = device.makeTexture(descriptor: d) { return tile }
            }
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }

        if let previous, previous.width == width, previous.height == height, previous.pixelFormat == format,
            previous.device.registryID == device.registryID
        {
            pieces = previous
        } else {
            guard let made = texture(width, height) else { return nil }
            pieces = made
        }
        guard let glow = texture(width, height, temporary: !glowing) else { return nil }
        self.glow = glow
        var levels: [MTLTexture] = []
        if glowing {
            for shift in 1...6 {
                guard let level = texture(width >> shift, height >> shift) else { return nil }
                levels.append(level)
            }
        }
        self.levels = levels
    }

    var glowing: Bool { !levels.isEmpty }

    func matchesSize(of target: MTLTexture) -> Bool {
        pieces.width == target.width && pieces.height == target.height
    }

    /// With Glow off the composite still needs two valid shader bindings. Only the pieces contribute.
    var nearGlow: MTLTexture { levels.isEmpty ? pieces : levels[1] }
    var farGlow: MTLTexture { levels.isEmpty ? pieces : levels[levels.count - 2] }

    /// A memoryless attachment has no persistent storage to surrender. Visit every other texture even
    /// if a previous one was lost, so none is left volatile when the renderer resumes.
    @discardableResult
    func setPurgeableState(_ state: MTLPurgeableState) -> Bool {
        var lost = pieces.setPurgeableState(state) == .empty
        if glow.storageMode != .memoryless, glow.setPurgeableState(state) == .empty { lost = true }
        for level in levels where level.setPurgeableState(state) == .empty { lost = true }
        return lost
    }

    var allocations: String {
        let named = [("pieces", pieces), ("glow", glow)] + levels.enumerated().map { ("level \($0.offset + 1)", $0.element) }
        return named.map { name, texture in
            "\(name) \(texture.width)x\(texture.height) \(String(format: "%.1f", Double(texture.allocatedSize) / 1_048_576)) MB"
        }.joined(separator: ", ")
    }
}
