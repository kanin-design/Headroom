import AppKit
import Foundation

/// Agent socket diagnostics and scripted answers.
enum ScriptAgents {
    enum AgentsStep: String, CaseIterable {
        case agents, agentanswer, agentremove, agentswindow
    }

    @MainActor
    static func run(_ command: AgentsStep, _ argument: String, chooseFromAppMenu: (String) -> Bool) async {
        let agents = Agents.shared
        func line(_ identities: [AgentIdentity]) -> String {
            identities.isEmpty ? "none" : identities.map { "\($0.name) (\($0.program), \($0.signer ?? "not signed"))" }.joined(separator: "; ")
        }
        switch command {
        case .agents:
            print("agents: socket \(AgentServer.door.host.socketPath)")
            print("  connected: " + line(agents.connected.map(\.identity)))
            print("  asking: " + line(agents.requests.map(\.identity)))
            print("  allowed: " + line(agents.allowed.map(\.identity)))
            for one in agents.activity.suffix(12) { print("  did: \(one.agent): \(one.what)") }
        case .agentanswer:
            // The answer is given the moment an agent asks, so the question isn't left on screen for anyone else to answer.
            let started = Date()
            while agents.requests.isEmpty, Date().timeIntervalSince(started) < 20 { try? await Task.sleep(for: .milliseconds(30)) }
            guard let request = agents.requests.first else { print("agentanswer \(argument): nobody asked"); return }
            agents.answer(request, argument == "allow" ? .allow : (argument == "look" ? .lookOnly : .deny))
            print("agentanswer \(argument): \(request.identity.name)")
        case .agentremove:
            let gone = agents.allowed
            for one in gone { agents.remove(one) }
            print("agentremove: \(gone.count) removed")
        case .agentswindow:
            // The Agents window, as the app menu opens it, and every window there is, by the number a photograph is asked for.
            if !chooseFromAppMenu("Agents…") { print("no Agents item") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                for w in NSApp.windows where w.isVisible {
                    print(
                        "agentswindow: window \(w.windowNumber) \"\(w.title)\" \(Int(w.frame.width))x\(Int(w.frame.height))\(w.isSheet ? " sheet" : "")"
                    )
                }
            }
        }
    }
}
