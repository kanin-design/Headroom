import SwiftUI

/// The inspector beside the map: the mode's panel, or what a search found. In Changes, the time to compare with sits on
/// top; in Copies with Free Up, the duplicates take the place of the suggestions.
struct SidePanel: View {
    let model: AppModel

    /// How wide it opens. Wide enough for Free Up's evidence, ticks and plan, and you can drag it wider.
    static let idealWidth: CGFloat = 384

    var body: some View {
        Group {
            if model.isSearching {
                SearchPanel(model: model)
            } else {
                VStack(spacing: 0) {
                    if model.view == .changes { ChangesWindow(model: model) }
                    Group {
                        if model.mode == .backup {
                            BackupPanel(model: model)
                        } else if model.view == .copies {
                            CopiesPanel(model: model)
                        } else {
                            FreeUpPanel(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    NextStepBar(model: model)
                }
            }
        }
        // Never taller than the window. Measured as if it had no width at all, a line that wraps rather than being cut
        // short counts as hundreds of points tall, and without this the inspector grew to fit it: the list's top went under
        // the toolbar and the bar below it off the bottom of the window.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}
