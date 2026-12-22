import AppKit
import SwiftUI

extension NSApplication {
    /// Quits once this turn of the run loop is over, as the Quit menu does, rather than from inside a task. A quit that has
    /// to wait, for a clean to stop or a new version to go in place, waits in a run loop of its own, and work on the main
    /// actor can only go on there when the quit didn't start inside some.
    func terminateSoon() {
        perform(#selector(terminate(_:)), with: nil, afterDelay: 0)
    }
}

extension [String] {
    /// What follows a flag on the command line: `--script steps.txt` gives `steps.txt`.
    func value(after flag: String) -> String? {
        guard let at = firstIndex(of: flag), at + 1 < count else { return nil }
        return self[at + 1]
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Scanner.askForEnoughOpenFiles()
        if ScriptRunner.path != nil {
            // Checking itself: stay out of the way of whatever you're doing.
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
        ScriptRunner.startIfAsked()
        Updater.shared.checkAtLaunch()
        AgentServer.door.open()
        // Another copy that was running has the door. When it quits, agents reach this one.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) {
            let gone = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard gone?.bundleIdentifier == Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { _ = AgentServer.door.open() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AgentServer.door.close() }
        Saves.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A clean, or emptying the Trash, stops at the next safe point and writes down where it got to, so what's in the Trash
    /// stays on record and a clean can still be undone. Putting a clean back finishes first. If a new version is going into
    /// place at the same time, the quit waits for that too: see `AppModel.quitWhenNothingIsLeft`.
    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        // Halfway through swapping in a new version, the app could be left in the Trash with the new one not yet in place.
        let installing = Updater.shared.isInstalling
        if installing { Updater.shared.quitWhenInPlace = true }
        guard model.isCleaning else {
            if installing { return .terminateLater }
            model.savePlan()
            return .terminateNow
        }
        model.quitAfterClean = true
        model.stopCleaning()
        model.driveJob?.stop.value = true
        return .terminateLater
    }
}

extension Scene {
    /// A small window of its own: no title bar, its content's size, dragged by its background, opened only when asked for,
    /// in the middle of the screen, and with no menu commands of its own.
    fileprivate func smallWindow() -> some Scene {
        windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .windowBackgroundDragBehavior(.enabled)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            .defaultPosition(.center)
            .commandsRemoved()
    }
}

struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window(UIText.Shared.appName, id: "main") {
            // The narrowest is RootView's, which depends on the inspector.
            RootView()
                .frame(minHeight: 620)
                // A scripted check stays behind whatever you're doing, and its clicks have to count anyway.
                .allowsWindowActivationEvents(ScriptRunner.path != nil ? true : nil)
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1440, height: 900)
        // The window opens where you left it, as big as you left it. A scripted check opens at the default size and saves
        // neither, so resizing or moving its window can't change yours.
        .restorationBehavior(AppModel.remembersWindow ? .automatic : .disabled)
        .commands {
            HeadroomCommands()
        }

        Window(UIText.Shared.aboutHeadroom, id: "about") {
            AboutView()
                .windowMinimizeBehavior(.disabled)
                .windowResizeBehavior(.disabled)
                .windowFullScreenBehavior(.disabled)
        }
        .smallWindow()

        Window(UIText.Windows.agents, id: "agents") {
            AgentsView()
                .windowMinimizeBehavior(.disabled)
                .windowFullScreenBehavior(.disabled)
        }
        .smallWindow()

        Window(UIText.Windows.fullDiskAccess, id: "access") {
            AccessGuideView()
                .windowMinimizeBehavior(.disabled)
                .windowResizeBehavior(.disabled)
                .windowFullScreenBehavior(.disabled)
        }
        .smallWindow()

        Window(UIText.Windows.update, id: "update") {
            UpdateView()
                .windowMinimizeBehavior(.disabled)
                .windowResizeBehavior(.disabled)
                .windowFullScreenBehavior(.disabled)
        }
        .smallWindow()
    }
}
