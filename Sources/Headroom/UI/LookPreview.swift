import AVKit
import AppKit
import QuickLookUI
import SwiftUI

/// A film, played where it is with macOS's own controls. A click on the picture plays it or pauses it, and the bar along
/// the bottom, which shows when the pointer is over the film, is the controls'.
struct LookFilm: View {
    let model: AppModel
    let url: URL
    @State private var film: FilmPlayer?

    var body: some View {
        ZStack {
            FilmView(player: film?.player) { film?.toggle() }
            if film?.isPlaying != true {
                // A symbol drawn as big as the play button it is, not words.
                Image(systemName: "play.fill")
                    .font(Kit.Font.playMark)
                    .foregroundStyle(Kit.Text.primary)
                    .frame(width: 64, height: 64)
                    .glassEffect(.regular, in: Circle())
                    .allowsHitTesting(false)
                    .transition(Motion.arrival(from: .bottom).combined(with: .scale(scale: 0.9)))
            }
        }
        .task(id: url) {
            film?.stop()
            film = FilmPlayer(url: url, model: model)
        }
        .onDisappear {
            film?.stop()
            film = nil
        }
    }
}

/// A film's player, and whether it's playing, for as long as the card shows the film. Whatever starts or stops it, the
/// picture or the controls, the card hears of it.
@MainActor @Observable
private final class FilmPlayer {
    let player: AVPlayer
    private(set) var isPlaying = false
    @ObservationIgnored private var watch: NSKeyValueObservation?
    @ObservationIgnored private weak var model: AppModel?

    init(url: URL, model: AppModel) {
        player = AVPlayer(url: url)
        self.model = model
        model.lookIsPlaying = false
        watch = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.playing(playing) }
        }
    }

    private func playing(_ now: Bool) {
        guard now != isPlaying else { return }
        Motion.animate(.easeOut(duration: 0.15)) { isPlaying = now }
        model?.lookIsPlaying = now
    }

    func toggle() {
        if player.timeControlStatus == .paused {
            // From the start again once it has reached the end.
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        } else {
            player.pause()
        }
    }

    func stop() {
        player.pause()
        watch = nil
        model?.lookIsPlaying = false
    }
}

private struct FilmView: NSViewRepresentable {
    let player: AVPlayer?
    /// A click on the picture.
    let click: () -> Void

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.player = player
        // A click on the picture is taken between the picture and the controls, where AVKit leaves room for an app's own
        // views: wherever the controls are, and however tall, a click on them stays theirs.
        if let overlay = view.contentOverlayView {
            let clicks = FilmClickLayer(frame: overlay.bounds)
            clicks.autoresizingMask = [.width, .height]
            clicks.click = click
            overlay.addSubview(clicks)
        }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
        for case let clicks as FilmClickLayer in view.contentOverlayView?.subviews ?? [] { clicks.click = click }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

/// Plays a film or pauses it at a click on its picture. A double-click opens the film in its app, which the card's own
/// watch of the mouse sees to (`AppModel.watchLookEvents`), so only the first click of one is this layer's. It's the first
/// click in a window that never takes the keyboard, so it counts, and dragging on the picture doesn't move the window.
private final class FilmClickLayer: NSView {
    var click: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 1, bounds.contains(convert(event.locationInWindow, from: nil)) { click() }
    }
}

/// macOS's own preview: a PDF scrolls, a song plays, and whatever else it can read looks as it does in the Finder.
struct LookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        // Optional only because its Objective-C init returns `id`: it makes a view for any frame.
        // swift-format-ignore: NeverForceUnwrap
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
