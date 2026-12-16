import SwiftUI

struct BottomArea: View {
    let model: AppModel
    let ring: RingGeometry

    var body: some View {
        // The glass down here (the drive selectors, a message, a tip, the Full Disk Access card, who's connected) is drawn
        // together, as Apple asks for glass on several views: what slides in over the drive row doesn't lay glass on glass.
        // Spacing 0: pieces of glass join only where they meet, so at rest each is its own shape, as before.
        GlassEffectContainer(spacing: 0) {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 10) {
            AgentsConnected()
            if let message = model.message {
                MessageCard(model: model, message: message)
                    .transition(Motion.arrival(from: .bottom))
            }
            if let tip = model.tip {
                HStack(spacing: 12) {
                    Text(tip)
                        .font(Kit.Font.name)
                        .foregroundStyle(Kit.Text.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if model.tipOffersUndo {
                        Button(UIText.Shared.undo) { model.undoCommand() }
                            .buttonStyle(.textLink(Kit.green, font: Kit.Font.strong))
                            .pointerStyle(.link)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: Capsule())
                .transition(.opacity)
            }
            if !model.hasFullAccess && !model.accessCardDismissed, model.volume?.isBoot == true {
                AccessCard(model: model)
                    .transition(Motion.arrival(from: .bottom))
            }
            DriveRow(model: model)
        }
        .padding(.bottom, 12)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: model.message)
        .animation(.easeOut(duration: 0.18), value: model.tip)
        .animation(.easeOut(duration: 0.18), value: Agents.shared.connected)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: model.focus)
    }
}

private struct MessageCard: View {
    let model: AppModel
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Text(message)
                .font(Kit.Font.name)
                .foregroundStyle(Kit.Text.primary)
            Button {
                model.message = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.symbol)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: Capsule())
    }
}

/// Explains the hatched piece: Headroom reads nothing until macOS lets it read everything.
private struct AccessCard: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "lock.fill")
                .font(Kit.Font.headline)
                .foregroundStyle(Kit.Text.secondary)
            Text(UIText.Shared.needsFullDiskAccess)
                .font(Kit.Font.headline)
                .foregroundStyle(Kit.Text.primary)
            Button(UIText.Messages.allowAccess) { openWindow(id: "access") }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .help(UIText.Messages.allowAccessHelp)
            Button {
                model.accessCardDismissed = true
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.symbol)
            .help(UIText.Messages.accessNotNowHelp)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
