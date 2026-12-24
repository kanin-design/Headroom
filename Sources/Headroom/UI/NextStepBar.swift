import SwiftUI

/// One place for the next thing to do: plan, review, clean, empty. It stays in the same spot, so a safe cleanup is the same
/// button pressed a few times, with the ring showing what each press did. How a clean is going, and how it ended, is the card
/// at the top of the list, as Backup's runs are; down here are only the buttons.
struct NextStepBar: View {
    let model: AppModel

    var body: some View {
        Group {
            if model.mode == .backup {
                BackupBar(model: model)
            } else if model.cleanProgress != nil {
                cleaning
            } else if let after = model.afterClean {
                afterClean(after)
            } else if !model.plan.isEmpty {
                planned
            } else {
                nothing
            }
        }
        .animation(.snappy(duration: 0.22), value: model.plan.count)
    }

    /// One row: the big button, and beside it what else can be done. It's as tall whatever it holds, so the list above it
    /// never moves.
    private func bar<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: Kit.Space.regular) { buttons() }
            .modifier(BarChrome())
    }

    /// Nothing ticked yet, so nothing to do. What you just unticked can come back from here.
    private var nothing: some View {
        bar {
            Button(UIText.Shared.nothingSelected) {}
                .disabled(true)
                .buttonStyle(GoButton())
            if !model.clearedItems.isEmpty {
                BarSideButton(title: UIText.BottomBar.restoreSelection) {
                    Motion.animate(.snappy(duration: 0.2)) { model.restoreCleared() }
                }
            }
        }
    }

    /// The one button: it does what the ticks say. Whatever needs a look stays ticked, and stays put.
    private var planned: some View {
        let count = model.plan.count
        let ready = model.readyItems
        let partial = model.tree?.isPartial == true
        let onlyTrash = model.plan.items.allSatisfy(\.isEmptyTrash)
        let frees = model.cleanFrees
        let label =
            partial
            ? model.hasFullAccess ? UIText.Shared.waitingForScan : UIText.Shared.needsFullDiskAccess
            : ready.isEmpty
                ? UIText.Shared.needsAttention
                : onlyTrash
                    ? UIText.BottomBar.emptyTrash(formatBytes(frees))
                    : ready.count == count
                        ? UIText.BottomBar.clean(formatBytes(frees))
                        : UIText.BottomBar.clean(ready.count, of: count, formatBytes(frees))
        return bar {
            Button {
                model.cleanNow()
            } label: {
                Text(label)
                    .lineLimit(1)
                    .contentTransition(Motion.rolling())
            }
            .disabled(partial || ready.isEmpty || model.isCleaning)
            .buttonStyle(GoButton())
            .help(onlyTrash ? "" : UIText.BottomBar.cleanHelp)
            .animation(.snappy(duration: 0.25), value: frees)
            BarSideButton(title: UIText.Shared.deselectAll) { Motion.animate(.snappy(duration: 0.2)) { model.clearPlan() } }
        }
    }

    /// While it cleans: Stop, as Backup has while it moves.
    private var cleaning: some View {
        bar {
            Button(UIText.Shared.stop) { model.stopCleaning() }
                .buttonStyle(SoftButton())
                .frame(maxWidth: .infinity)
        }
    }

    /// What's in the Trash waits for your word: delete it for good, put it back, or leave it there. While it's being deleted,
    /// the button that started it waits too. Once it's done, the card says what it freed, and the bar is back to the plan.
    @ViewBuilder
    private func afterClean(_ after: AfterClean) -> some View {
        switch after.state {
        case .waiting:
            bar {
                DeleteForGoodButton(title: after.includesOldTrash ? UIText.BottomBar.emptyTrash : UIText.BottomBar.deletePermanently) {
                    model.emptyNow()
                }
                BarSideButton(title: after.things.isEmpty ? UIText.BottomBar.cancel : UIText.Shared.undo) { model.undoClean() }
                BarSideButton(title: UIText.BottomBar.notNow) { Motion.animate(.snappy(duration: 0.2)) { model.leaveInTrash() } }
                    .help(UIText.BottomBar.leaveInTrashHelp)
            }
        case .emptying:
            bar {
                Button(after.includesOldTrash ? UIText.BottomBar.emptyTrash : UIText.BottomBar.deletePermanently) {}
                    .buttonStyle(GoButton(kind: .deletes))
                    .disabled(true)
            }
        case .done:
            if !model.plan.isEmpty { planned } else { nothing }
        }
    }
}

/// A quieter button at the end of the bar, as wide as its words: Deselect all, Undo, Not now. The big one takes the rest.
struct BarSideButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(SoftButton())
            .fixedSize()
    }
}
