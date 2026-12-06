import AppKit
import Foundation
import Observation

/// An agent the user allowed, and when.
public struct AllowedAgent: Codable, Identifiable, Equatable, Sendable {
    /// Which agent: its name and its program.
    public var identity: AgentIdentity
    /// When the user allowed it.
    public var allowed: Date
    /// When it last asked for something, if it has.
    public var lastUsed: Date?
    /// Whether it may call the tools that change what's shown or selected (`AgentTool.selects`), or only look.
    public var maySelect = false
    /// What the approval is remembered by: `AgentIdentity.key`.
    public var id: String { identity.key }

    /// An agent allowed at a time, to select or only to look.
    public init(identity: AgentIdentity, allowed: Date, maySelect: Bool) {
        self.identity = identity
        self.allowed = allowed
        self.maySelect = maySelect
    }

    /// One saved before agents could be allowed to select was allowed to look, and that's what it keeps.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identity = try values.decode(AgentIdentity.self, forKey: .identity)
        allowed = try values.decode(Date.self, forKey: .allowed)
        lastUsed = try values.decodeIfPresent(Date.self, forKey: .lastUsed)
        maySelect = try values.decodeIfPresent(Bool.self, forKey: .maySelect) ?? false
    }
}

/// What the user can say to an agent that asks.
public enum AgentDecision: Sendable {
    /// It may look and call every tool.
    case allow
    /// It may look: tools that select or change what's shown are refused.
    case lookOnly
    /// It gets nothing, and its program isn't asked about again, under any name, until the app is opened again.
    case deny
}

/// An agent waiting for the user's answer.
public struct AgentRequest: Identifiable, Equatable, Sendable {
    /// Which agent is asking: its name and its program.
    public var identity: AgentIdentity
    /// The agent's `AgentIdentity.key`.
    public var id: String { identity.key }
}

/// An agent that's connected now.
public struct ConnectedAgent: Identifiable, Equatable, Sendable {
    /// The connection: an agent connected twice is listed twice.
    public var id: UUID
    /// Which agent: its name and its program.
    public var identity: AgentIdentity
    /// When it connected.
    public var since: Date
}

/// Something an agent asked for, or something the user decided about it.
public struct AgentActivity: Identifiable, Equatable, Sendable {
    /// Tells one line of the list from another.
    public var id = UUID()
    /// When it asked.
    public var date: Date
    /// The agent's name.
    public var agent: String
    /// What it asked for, in a line.
    public var what: String
}

/// Which agents may use the app. Nothing is answered until the user has allowed the agent that asks, and what they allowed
/// is remembered, in the door's folder, until they remove it.
///
/// Show it in the app with `AgentAccessView` and `agentQuestion(_:)`, or with views of your own: it's observable.
@MainActor
@Observable
public final class Agents {
    /// Agents the user allowed, in the order they were allowed.
    public private(set) var allowed: [AllowedAgent] = []
    /// Agents waiting for the user's answer, first come first.
    public private(set) var requests: [AgentRequest] = []
    /// Agents connected now. One agent may be connected more than once.
    public private(set) var connected: [ConnectedAgent] = []
    /// What agents asked for and what the user decided, oldest first, the last `longestActivity` of it.
    public private(set) var activity: [AgentActivity] = []

    /// Programs turned down since the app started, by `AgentIdentity.programKey`: the name an agent gives itself is its own
    /// to choose, so a new one doesn't get it asked about again. Not until the app is opened again.
    @ObservationIgnored private var refused: Set<String> = []
    @ObservationIgnored private var waiting: [String: [UUID: Waiting]] = [:]
    /// When each agent's `lastUsed` was last written to the file.
    @ObservationIgnored private var lastSaved: [String: Date] = [:]
    @ObservationIgnored private let file: URL?

    /// A call waiting for the user's answer, and the clock that gives up on it.
    private struct Waiting {
        var call: CheckedContinuation<Bool?, Never>
        var givingUp: Task<Void, Never>
    }

    /// How long a call waits for the user's answer before the agent is told to try again.
    public nonisolated static let patience: Duration = .seconds(90)
    /// As much as the list of what agents did holds.
    public static let longestActivity = 200
    /// As many questions as wait for the user at once. Others are put to them as these are answered.
    public static let mostRequests = 5

    /// The list saved in `file`, if there is one. Without a file nothing is remembered past this run.
    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([AllowedAgent].self, from: data) {
            allowed = saved
        }
    }

    /// Where an agent stands with the user.
    public enum Standing: Sendable {
        /// The user allowed it.
        case allowed
        /// The user turned its program down since the app was opened.
        case refused
        /// The user hasn't answered about it.
        case asking
    }

    /// Whether this agent is allowed, was turned down since the app started, or hasn't been answered about.
    public func standing(of identity: AgentIdentity) -> Standing {
        if allowed.contains(where: { $0.id == identity.key }) { return .allowed }
        return refused.contains(identity.programKey) ? .refused : .asking
    }

    // MARK: Connections

    /// An agent has connected and said who it is. One the user hasn't answered about yet is put to them.
    func arrived(_ id: UUID, _ identity: AgentIdentity) {
        adopt(identity)
        connected.removeAll { $0.id == id }
        connected.append(ConnectedAgent(id: id, identity: identity, since: Date()))
        ask(about: identity)
    }

    /// Puts an agent to the user, if they haven't answered about it. One question for a program at a time, whatever names it
    /// gives, and `mostRequests` in all: the rest are asked about as those are answered.
    private func ask(about identity: AgentIdentity) {
        guard standing(of: identity) == .asking, requests.count < Self.mostRequests,
            !requests.contains(where: { $0.identity.programKey == identity.programKey })
        else { return }
        requests.append(AgentRequest(identity: identity))
        // In the Dock, when the app isn't in front: a question is waiting.
        NSApp?.requestUserAttention(.informationalRequest)
    }

    /// Puts the agents that are connected and still unanswered to the user, as far as there's room.
    private func askTheRest() {
        for agent in connected { ask(about: agent.identity) }
    }

    /// An approval saved before programs were remembered by what they're signed as is rewritten for the agent it was for, the
    /// first time that agent comes back: one entry, however many versions of its program had been allowed.
    private func adopt(_ identity: AgentIdentity) {
        let old = allowed.indices.filter { identity.isMeant(by: allowed[$0].identity) }
        guard let first = old.first else { return }
        if !allowed.contains(where: { $0.id == identity.key }), var kept = old.map({ allowed[$0] }).max(by: { $0.allowed < $1.allowed }) {
            kept.identity = identity
            kept.lastUsed = old.compactMap { allowed[$0].lastUsed }.max()
            allowed[first] = kept
            for at in old.dropFirst().reversed() { allowed.remove(at: at) }
        } else {
            for at in old.reversed() { allowed.remove(at: at) }
        }
        save()
    }

    func left(_ id: UUID) {
        guard let gone = connected.first(where: { $0.id == id }) else { return }
        connected.removeAll { $0.id == id }
        // Nobody is left to hear the answer.
        if !connected.contains(where: { $0.identity.key == gone.identity.key }) {
            requests.removeAll { $0.id == gone.identity.key }
            settle(gone.identity.key, nil)
            askTheRest()
        }
    }

    // MARK: Asking

    /// Whether this agent may have an answer: true or false once the user has said, nil if they haven't within `patience`.
    func mayAnswer(_ identity: AgentIdentity, patience: Duration = Agents.patience) async -> Bool? {
        switch standing(of: identity) {
        case .allowed: return true
        case .refused: return false
        case .asking: break
        }
        // One allowed and then removed asks again, as a new one would.
        ask(about: identity)
        let ticket = UUID()
        let key = identity.key
        return await withCheckedContinuation { continuation in
            let givingUp = Task { @MainActor in
                guard (try? await Task.sleep(for: patience)) != nil else { return }
                if let still = self.waiting[key]?.removeValue(forKey: ticket) { still.call.resume(returning: nil) }
                if self.waiting[key]?.isEmpty == true { self.waiting[key] = nil }
            }
            waiting[key, default: [:]][ticket] = Waiting(call: continuation, givingUp: givingUp)
        }
    }

    /// How many calls are waiting for the user's answer.
    var waitingCalls: Int { waiting.values.reduce(0) { $0 + $1.count } }

    private func settle(_ key: String, _ answer: Bool?) {
        for (_, one) in waiting.removeValue(forKey: key) ?? [:] {
            one.givingUp.cancel()
            one.call.resume(returning: answer)
        }
    }

    /// The user's answer to an agent that asked. A call that's waiting for it goes on at once.
    public func answer(_ request: AgentRequest, _ decision: AgentDecision) {
        requests.removeAll { $0.id == request.id }
        if decision == .deny {
            refused.insert(request.identity.programKey)
        } else {
            allowed.removeAll { $0.id == request.id }
            allowed.append(AllowedAgent(identity: request.identity, allowed: Date(), maySelect: decision == .allow))
            refused.remove(request.identity.programKey)
            save()
        }
        note(request.identity, decision == .allow ? "Allowed" : (decision == .lookOnly ? "Allowed to look" : "Not allowed"))
        settle(request.id, decision != .deny)
        askTheRest()
    }

    /// Whether an agent the user allowed may select things, or only look.
    public func maySelect(_ identity: AgentIdentity) -> Bool {
        allowed.first { $0.id == identity.key }?.maySelect ?? false
    }

    /// Lets an allowed agent select, or only look.
    public func setMaySelect(_ agent: AllowedAgent, _ may: Bool) {
        guard let at = allowed.firstIndex(where: { $0.id == agent.id }), allowed[at].maySelect != may else { return }
        allowed[at].maySelect = may
        save()
        note(agent.identity, may ? "Allowed to select" : "Allowed to look only")
    }

    /// Takes back what the user allowed. An agent that's connected gets no more answers, and has to ask again.
    public func remove(_ agent: AllowedAgent) {
        allowed.removeAll { $0.id == agent.id }
        save()
        note(agent.identity, "Removed")
    }

    // MARK: What they did

    func note(_ identity: AgentIdentity, _ what: String) {
        activity.append(AgentActivity(date: Date(), agent: identity.name, what: what))
        if activity.count > Self.longestActivity { activity.removeFirst(activity.count - Self.longestActivity) }
    }

    /// An allowed agent asked for something, and got it.
    func used(_ identity: AgentIdentity, _ what: String, at now: Date = Date()) {
        note(identity, what)
        guard let at = allowed.firstIndex(where: { $0.id == identity.key }) else { return }
        allowed[at].lastUsed = now
        // Written down at most once a minute: it's only for the list.
        if lastSaved[identity.key].map({ now.timeIntervalSince($0) > 60 }) ?? true {
            lastSaved[identity.key] = now
            save()
        }
    }

    /// Written whole each time, in place of the file before: the list is a few lines long.
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(allowed) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
