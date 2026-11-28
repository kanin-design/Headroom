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

    /// The big button, and the row under it. The row keeps its room when it's empty, so the bar is as tall whatever it
    /// holds and the list above it never moves.
    private func bar<Main: View, Second: View>(@ViewBuilder _ main: () -> Main, @ViewBuilder second: () -> Second) -> some View {
        VStack(alignment: .leading, spacing: Kit.Space.regular) {
            main()
            BarSecondRow(content: second)
        }
        .modifier(BarChrome())
    }

    private func bar<Main: View>(@ViewBuilder _ main: () -> Main) -> some View {
        bar(main) { EmptyView() }
    }

    /// Nothing ticked yet, so nothing to do. What you just unticked can come back from here.
    private var nothing: some View {
        bar {
            Button(UIText.Shared.nothingSelected) {}
                .disabled(true)
                .buttonStyle(GoButton())
        } second: {
            if !model.clearedItems.isEmpty {
                Button(UIText.BottomBar.restoreSelection) { Motion.animate(.snappy(duration: 0.2)) { model.restoreCleared() } }
                    .buttonStyle(.textLink)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// The one button: it does what the ticks say. Whatever needs a look stays ticked, and stays put.
    private var planned: some View {
        let count = model.plan.count
        let ready = model.readyItems
        let partial = model.tree?.isPartial == true
        let onlyTrash = model.plan.items.allSatisfy(\.isEmptyTrash)
        let label =
            partial
            ? UIText.Shared.waitingForScan
            : ready.isEmpty
                ? UIText.Shared.needsAttention
                : onlyTrash
                    ? UIText.BottomBar.emptyTrash(formatBytes(cleanBytes(ready)))
                    : ready.count == count
                        ? UIText.BottomBar.clean(formatBytes(model.planNumbers.total))
                        : UIText.BottomBar.clean(ready.count, of: count, formatBytes(cleanBytes(ready)))
        return bar {
            Button {
                model.cleanNow()
            } label: {
                Text(label)
                    .contentTransition(Motion.rolling())
            }
            .disabled(partial || ready.isEmpty || model.isCleaning)
            .buttonStyle(GoButton())
            .help(onlyTrash ? "" : UIText.BottomBar.cleanHelp)
            .animation(.snappy(duration: 0.25), value: model.planNumbers.total)
        } second: {
            HStack(spacing: Kit.Space.medium) {
                Spacer(minLength: 0)
                Button(UIText.Shared.deselectAll) { Motion.animate(.snappy(duration: 0.2)) { model.clearPlan() } }
                    .buttonStyle(.textLink)
            }
        }
    }

    private func cleanBytes(_ items: [PlanItem]) -> UInt64 {
        items.reduce(0) { $0 &+ (model.planNumbers.byItem[$1.id] ?? $1.lastKnownBytes) }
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
                HStack(spacing: Kit.Space.regular) {
                    Button {
                        model.emptyNow()
                    } label: {
                        Text(after.includesOldTrash ? UIText.BottomBar.emptyTrash : UIText.BottomBar.deletePermanently)
                    }
                    .buttonStyle(GoButton())
                    Button(after.things.isEmpty ? UIText.BottomBar.cancel : UIText.Shared.undo) { model.undoClean() }
                        .buttonStyle(SoftButton())
                        .fixedSize()
                }
            } second: {
                HStack(spacing: Kit.Space.medium) {
                    if !model.plan.isEmpty {
                        Text(UIText.BottomBar.stillSelected(model.plan.count))
                            .font(Kit.Font.detail)
                            .foregroundStyle(Kit.Text.tertiary)
                    }
                    Spacer(minLength: 0)
                    Button(UIText.BottomBar.notNow) { Motion.animate(.snappy(duration: 0.2)) { model.leaveInTrash() } }
                        .buttonStyle(.textLink)
                        .help(UIText.BottomBar.leaveInTrashHelp)
                }
            }
        case .emptying:
            bar {
                Button(after.includesOldTrash ? UIText.BottomBar.emptyTrash : UIText.BottomBar.deletePermanently) {}
                    .buttonStyle(GoButton())
                    .disabled(true)
            }
        case .done:
            if !model.plan.isEmpty { planned } else { nothing }
        }
    }
}

/// The row under the bar's big button: a text link and what goes with it, or, when there's nothing to say, its room. The bar
/// is then as tall in every state, so the list above it doesn't move as the row comes and goes.
struct BarSecondRow<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ZStack(alignment: .leading) {
            // As tall as a text link, whether one is there or not.
            Button(UIText.Shared.deselectAll) {}
                .buttonStyle(.textLink)
                .hidden()
                .accessibilityHidden(true)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
