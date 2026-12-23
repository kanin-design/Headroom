import AppKit
import SwiftUI

/// Backup's bar under the inspector: the Move button, which says where to, and what to do first when it can't.
struct BackupBar: View {
    let model: AppModel

    /// The one to press: Move for files on this Mac, otherwise what fits what's picked on the drive.
    static func main(of actions: [AppModel.BackupAction]) -> AppModel.BackupAction? {
        actions.first { $0.kind == .move } ?? actions.first { $0.kind == .copyToMac } ?? actions.first { $0.kind == .verify }
    }

    var body: some View {
        let count = model.backup.items.count
        let main = Self.main(of: model.backupActions)
        VStack(alignment: .leading, spacing: Kit.Space.regular) {
            if let job = model.driveJob, job.isRunning {
                Button(UIText.Shared.stop) { job.stop.value = true }
                    .buttonStyle(SoftButton())
                    .frame(maxWidth: .infinity)
                BarSecondRow {}
            } else if let main {
                Button {
                    model.perform(main)
                } label: {
                    // At the button's size, as every bar button's words are; what doesn't fit is in the tooltip.
                    Text(main.blocked ?? main.title)
                        .lineLimit(1)
                }
                .buttonStyle(GoButton(kind: .moves))
                .disabled(main.blocked != nil || model.isCleaning)
                .help(main.blocked ?? "")
                BarSecondRow {
                    secondRow(main, count: count)
                }
            } else {
                Button(UIText.Shared.nothingSelected) {}
                    .disabled(true)
                    .buttonStyle(GoButton(kind: .moves))
                BarSecondRow {}
            }
        }
        .modifier(BarChrome())
    }

    private func secondRow(_ main: AppModel.BackupAction, count: Int) -> some View {
        HStack {
            if main.kind == .move, main.blocked == nil, main.files < count {
                Text(
                    UIText.Inspector.Backup.cantMove(count - main.files, to: model.backup.destination?.drive.name)
                )
                .font(Kit.Font.detail)
                .foregroundStyle(Kit.amber)
            }
            Spacer(minLength: Kit.Space.medium)
            Button(UIText.Shared.deselectAll) { Motion.animate(.snappy(duration: 0.2)) { model.clearBackup() } }
                .buttonStyle(.textLink)
                .disabled(model.isCleaning)
        }
    }
}

/// One action in the panel: what it does, for how many files and how much, or why it can't run now.
struct BackupActionCard: View {
    let action: AppModel.BackupAction
    let enabled: Bool
    /// Why the big button can't run now, which it says itself: an action held up by the same thing doesn't say it again.
    let saidBelow: String?
    let run: () -> Void

    private var symbol: String {
        switch action.kind {
        case .move: "arrow.right.circle"
        case .copy: "doc.on.doc"
        case .keep: "pin"
        case .copyToMac: "arrow.left.circle"
        case .verify: "checkmark.shield"
        case .delete: "trash"
        }
    }

    var body: some View {
        let isOn = enabled && action.blocked == nil
        let blocked = action.blocked == saidBelow ? nil : action.blocked
        Button(action: run) {
            HStack(spacing: Kit.rowInset) {
                VStack(alignment: .leading, spacing: Kit.Space.tight) {
                    Text(action.title)
                        .font(Kit.Font.strong)
                        .foregroundStyle(action.kind == .delete ? Kit.red : Kit.Text.primary)
                    // How many only when it's not all of what's selected: the summary above says that.
                    if let line = blocked ?? (action.partial ? action.detail : nil) {
                        Text(line)
                            .font(Kit.Font.detail.monospacedDigit())
                            .foregroundStyle(blocked == nil ? Kit.Text.tertiary : Kit.amber)
                    }
                }
                Spacer(minLength: Kit.Space.medium)
                Image(systemName: symbol)
                    .font(Kit.Font.headline.weight(.regular))
                    .foregroundStyle(Kit.Text.tertiary)
            }
        }
        .buttonStyle(.card)
        .disabled(!isOn)
    }
}
