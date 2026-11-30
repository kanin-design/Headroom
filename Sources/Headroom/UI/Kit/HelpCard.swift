import SwiftUI

/// What sits behind a ? beside a panel's title: a term and what it means, a line each, and a line under them. Copies and
/// search both use it.
struct HelpCard: View {
    let rows: [(term: String, means: String)]
    let footer: String

    var body: some View {
        VStack(alignment: .leading, spacing: Kit.rowInset) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(rows, id: \.term) { row in
                    HStack(alignment: .firstTextBaseline, spacing: Kit.Space.large) {
                        Text(row.term)
                            .font(Kit.Font.strong)
                            .frame(width: 62, alignment: .leading)
                        Text(row.means)
                            .font(Kit.Font.body)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(footer)
                .font(Kit.Font.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Kit.Space.section)
        .frame(width: 330)
    }
}

/// macOS's own help button: a ? in a circle, the system's way to say "what does this mean". It opens a `HelpCard`.
struct HelpButton: View {
    @Binding var isShown: Bool
    let help: String
    let rows: [(term: String, means: String)]
    let footer: String

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(Kit.Font.headline.weight(.regular))
                .foregroundStyle(isShown ? Kit.Text.primary : Kit.Text.tertiary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .popover(isPresented: $isShown, arrowEdge: .bottom) { HelpCard(rows: rows, footer: footer) }
    }
}
