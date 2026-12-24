import AppKit
import SwiftUI

/// Backup's bar under the inspector: the Move button, which says where to, and with no drive to move to, what to do first.
/// What else is in the way, as too little room on the drive, is on the card with the drive's room.
struct BackupBar: View {
    let model: AppModel

    /// The one to press: Move for files on this Mac, otherwise what fits what's picked on the drive.
    static func main(of actions: [AppModel.BackupAction]) -> AppModel.BackupAction? {
        actions.first { $0.kind == .move } ?? actions.first { $0.kind == .copyToMac } ?? actions.first { $0.kind == .verify }
    }

    var body: some View {
        let main = Self.main(of: model.backupActions)
        let first = model.destinationDrive == nil ? main?.blocked : nil
        HStack(spacing: Kit.Space.regular) {
            if let job = model.driveJob, job.isRunning {
                Button(UIText.Shared.stop) { job.stop.value = true }
                    .buttonStyle(SoftButton())
                    .frame(maxWidth: .infinity)
            } else if let main {
                Button {
                    model.perform(main)
                } label: {
                    // A drive's long name is cut here, and whole in the tooltip.
                    Text(first ?? main.title)
                        .lineLimit(1)
                }
                .buttonStyle(GoButton(kind: .moves))
                .disabled(main.blocked != nil || model.isCleaning)
                .help(main.blocked ?? main.title)
                BarSideButton(title: UIText.Shared.deselectAll) { Motion.animate(.snappy(duration: 0.2)) { model.clearBackup() } }
                    .disabled(model.isCleaning)
            } else {
                Button(UIText.Shared.nothingSelected) {}
                    .disabled(true)
                    .buttonStyle(GoButton(kind: .moves))
            }
        }
        .modifier(BarChrome())
    }
}

/// What else can be done with what a card shows, as small buttons in the card: Copy and Keep for files on this Mac, Copy to
/// Mac, Verify and Delete for files on the drive. The big button's own action isn't among them. One that's for only some of the
/// files says how many in its tooltip, and one that can't run now says why there.
struct BackupActionButtons: View {
    let actions: [AppModel.BackupAction]
    let enabled: Bool
    /// Why the big button can't run now, which it or the card says: an action held up by the same thing doesn't say it again.
    let said: String?
    let run: (AppModel.BackupAction) -> Void

    var body: some View {
        if !actions.isEmpty {
            VStack(alignment: .leading, spacing: Kit.Space.medium) {
                // Beside each other, or under each other when a drive's name is long.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Kit.Space.medium) { buttons }
                    VStack(alignment: .leading, spacing: Kit.Space.small) { buttons }
                }
                if let why = actions.compactMap(\.blocked).first(where: { $0 != said }) {
                    CardLine(text: why, colour: Kit.amber)
                }
            }
        }
    }

    private var buttons: some View {
        ForEach(actions) { action in
            Button(action.title) { run(action) }
                .buttonStyle(.pill(action.kind == .delete ? Kit.red : Kit.blue))
                .disabled(!enabled || action.blocked != nil)
                .help(action.blocked ?? (action.partial ? action.detail : ""))
        }
    }
}
