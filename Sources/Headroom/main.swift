import Foundation

// An agent's way in: this only relays to the app that's running, and never becomes the app itself.
if CommandLine.arguments.contains(AgentDoor.relayFlag) { AgentServer.relay() }
#if !HEADROOM_RELEASE
    if CommandLine.arguments.contains("--bench") {
        ScanBenchmark.run()
        exit(0)
    }
#endif
if ScriptRunner.path != nil {
    // Two things that would keep a scripted check's window from ever opening, so it waits forever at its first `scanned`:
    // the saved window state it would share with your copy, which a check that crashed leaves behind for the next one to
    // restore instead (as if started with `-ApplePersistenceIgnoreState YES`), and a word on the command line AppKit can't
    // pair with a flag, such as the YES in `--no-cache -ApplePersistenceIgnoreState YES`, which it would open as a file.
    var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    arguments["ApplePersistenceIgnoreState"] = true
    arguments["NSTreatUnknownArgumentsAsOpen"] = false
    UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
}
LaunchReads.begin()
HeadroomApp.main()
