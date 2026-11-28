import AppKit
import SwiftUI

/// The update window: what the new version brings and the choice to take it, then how the download is going.
struct UpdateView: View {
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openURL) private var openURL
    private let updater = Updater.shared

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            content
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 24)
        .frame(width: 440)
        .containerBackground(Palette.window, for: .window)
        // Only when it moves on to another kind of state: a download's progress changes the state ten times a second.
        .animation(.smooth(duration: 0.3), value: updater.state.kind)
        .onExitCommand { close() }
    }

    @ViewBuilder
    private var content: some View {
        switch updater.state {
        case .idle, .checking:
            heading(UIText.Windows.Update.checking, UIText.Windows.Update.youHave(Updater.currentShown))
            ProgressView()
                .controlSize(.small)
                .padding(.top, 18)
        case .upToDate:
            heading(UIText.Windows.Update.upToDate, UIText.Windows.Update.newest(Updater.currentShown))
            buttons {
                Spacer()
                Button(UIText.Windows.Update.ok) { close() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .couldNotCheck(let why):
            heading(UIText.Windows.Update.couldntCheck, why)
            buttons {
                Button(UIText.Windows.Update.ok) { close() }
                    .buttonStyle(.glass)
                Spacer()
                Button(UIText.Windows.Update.tryAgain) { updater.checkNow() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .available(let release):
            heading(UIText.Windows.Update.available(Updater.name(of: release)), UIText.Windows.Update.youHave(Updater.currentName(besides: release)))
            whatsNew(release)
            buttons {
                Button(UIText.Windows.Update.skipThisVersion) {
                    updater.skip(release)
                    dismissWindow()
                }
                .buttonStyle(.glass)
                .help(UIText.Windows.Update.skipHelp)
                Spacer()
                Button(UIText.Windows.Update.installUpdate) { updater.install(release) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .help(UIText.Windows.Update.installHelp)
            }
        case .downloading(let release, let received):
            heading(
                UIText.Windows.Update.downloading(Updater.name(of: release)),
                UIText.Windows.Update.progress(formatBytes(UInt64(max(received, 0))), of: formatBytes(UInt64(max(release.size, 0))))
            )
            ProgressView(value: Double(received), total: Double(max(release.size, 1)))
                .progressViewStyle(.linear)
                .padding(.top, 18)
            buttons {
                Spacer()
                Button(UIText.Windows.Update.cancel) { updater.cancel() }
                    .buttonStyle(.glass)
            }
        case .installing(let release):
            heading(UIText.Windows.Update.installing(Updater.name(of: release)), UIText.Windows.Update.willRelaunch)
            ProgressView()
                .controlSize(.small)
                .padding(.top, 18)
        case .failed(let release, let why):
            heading(UIText.Windows.Update.failed, why)
            buttons {
                Button(UIText.Windows.Update.downloadPage) { openURL(release.page) }
                    .buttonStyle(.glass)
                Spacer()
                Button(UIText.Windows.Update.tryAgain) { updater.install(release) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(Kit.Font.title)
                .foregroundStyle(Kit.Text.primary)
            Text(detail)
                .font(Kit.Font.body.monospacedDigit())
                .foregroundStyle(Kit.Text.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Kit.Space.large)
    }

    /// The notes' list of what's new, on glass. A long list scrolls rather than stretching the window.
    private func whatsNew(_ release: Updater.Release) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Kit.rowInset) {
                SectionHeading(text: UIText.Windows.Update.whatsNew, inset: 0)
                ForEach(Array(release.whatsNew.enumerated()), id: \.offset) { _, thing in
                    HStack(alignment: .firstTextBaseline, spacing: Kit.Space.regular) {
                        Text(UIText.Windows.Update.bullet)
                            .foregroundStyle(Kit.Text.quaternary)
                        Text(Self.markdown(thing))
                            .foregroundStyle(Kit.Text.primary)
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(Kit.Font.body)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(maxHeight: 230)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Kit.Radius.pane, style: .continuous))
        .padding(.top, 20)
    }

    private func buttons<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: Kit.rowInset) { content() }
            .controlSize(.large)
            .padding(.top, 22)
    }

    private static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private func close() {
        updater.dismiss()
        dismissWindow()
    }
}

extension Updater.State {
    /// Which kind of state it is, as the update window shows it: what's said and which buttons. Not how far a download has
    /// got, or why a check failed.
    enum Kind {
        case checking, upToDate, couldNotCheck, available, downloading, installing, failed
    }

    var kind: Kind {
        switch self {
        case .idle, .checking: .checking
        case .upToDate: .upToDate
        case .couldNotCheck: .couldNotCheck
        case .available: .available
        case .downloading: .downloading
        case .installing: .installing
        case .failed: .failed
        }
    }
}
