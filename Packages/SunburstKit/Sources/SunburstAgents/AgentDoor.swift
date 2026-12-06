import AppKit
import Foundation

/// The app agents talk to, as they're told it: its name, its version, what it's for, its tools, and the folder its door is
/// in. The app and the relay agents start (`relay(_:)`) are each given one.
public struct AgentHost: Sendable {
    /// The app's name: the server agents see, and what the messages they're told call it, as in "FolderMap is asking in
    /// its window".
    public var name: String
    /// The app's version, as agents are told it.
    public var version: String
    /// What every agent is told once, when it connects: what the app is for and how to use its tools.
    public var instructions: String
    /// The app's own folder, such as its folder in Application Support. The door is a socket file in it, `agent.sock`,
    /// and the agents the user allowed are kept in it, in `agents.json`. Its path must be short enough for a socket's,
    /// under about 90 characters.
    public var folder: URL
    /// Every tool, the app's own and any it adds, such as `SunburstAgentTools.tools`.
    public var tools: [AgentTool]
    /// Where the user changes what an agent may do, as an agent allowed only to look is told it when it calls a tool that
    /// selects: "under Agents in the app menu". Nil says only the app's name.
    public var accessSettingsLocation: String?

    /// An app as agents are told about it, with its door in `folder`.
    public init(
        name: String, version: String, instructions: String, folder: URL, tools: [AgentTool],
        accessSettingsLocation: String? = nil
    ) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.folder = folder
        self.tools = tools
        self.accessSettingsLocation = accessSettingsLocation
    }

    /// Where the door is: the socket file the app listens on and the relay connects to.
    public var socketPath: String { folder.appendingPathComponent("agent.sock").path }
    /// Where the agents the user allowed are kept.
    public var allowListFile: URL { folder.appendingPathComponent("agents.json") }
}

/// The door agents come in by. It listens on a socket file that only the user can open, speaks the Model Context Protocol
/// with each agent, asks the user about each agent before it answers anything, and hands each call the user allowed to the
/// app. Nothing listens on the network.
///
/// ```swift
/// let door = AgentDoor.open(host) { call in
///     switch call.tool {
///     case "reveal": return .json(["revealed": try reveal(call.arguments["path"] as? String)])
///     default: return try SunburstAgentTools.answer(call, chart: chart)
///     }
/// }
/// ```
///
/// A call reaches `answer` only from an agent the user allowed, and a tool that `selects` only from one allowed to select.
/// Agents reach the door through the app's own program, started with `--mcp` (see `relay(_:)`): give them
/// `AgentDoor.command`.
@MainActor
public final class AgentDoor {
    /// Carries out one call the user allowed: the answer, or an `AgentFailure` that says why there isn't one.
    public typealias Answer = @MainActor (AgentCall) async throws -> AgentReply

    /// What agents are told about the app, and where the door is.
    public let host: AgentHost
    /// Who's asking, who's allowed, who's connected, and what they did.
    public let agents: Agents
    /// The line each answered call adds to `agents.activity`. By default the tool and what it was given.
    public var describe: (AgentCall) -> String = AgentDoor.describe
    /// Whether the door is open: false before `open()`, and when another copy of the app has it.
    public private(set) var isOpen = false
    /// For a check: how long a call waits for the user's answer.
    @_spi(Diagnostics) public var patience = Agents.patience

    /// As many connections as the door keeps at once. Every agent session holds one, so one more than this is something
    /// gone wrong, and is hung up on.
    public nonisolated static let mostConnections = 32

    private let answer: Answer
    private var listener: AgentListener?
    private let live = Tally()
    /// The program agents start as their way in: this app's own, which only relays, so the agent is whatever started it.
    var relayProgram = Bundle.main.executablePath

    /// A door for this app, closed. Its `agents` are read from the folder at once, so a view can show them before it opens.
    public init(_ host: AgentHost, answer: @escaping Answer) {
        self.host = host
        self.answer = answer
        agents = Agents(file: host.allowListFile)
    }

    /// A door for this app, open.
    public static func open(_ host: AgentHost, answer: @escaping Answer) -> AgentDoor {
        let door = AgentDoor(host, answer: answer)
        door.open()
        return door
    }

    /// Starts listening. False when it couldn't, as when another copy of the app already listens there: agents reach that
    /// one.
    @discardableResult
    public func open() -> Bool {
        guard listener == nil else { return true }
        // A socket's path has room for 103 bytes, and a longer one can't be listened on at all.
        assert(host.socketPath.utf8.count < 104, "AgentHost.folder is too long for a socket's path: \(host.socketPath)")
        try? FileManager.default.createDirectory(at: host.folder, withIntermediateDirectories: true)
        let listener = AgentListener(path: host.socketPath)
        let helper = relayProgram
        // Weakly: a door that's let go without `close()` stops listening (`deinit`) instead of living on in its own thread.
        let opened = listener.start { [weak self, live] connection in
            guard let self, live.take(upTo: Self.mostConnections) else { return connection.discard() }
            Thread.detachNewThread {
                Self.serve(connection, door: self, helper: helper)
                live.give()
            }
        }
        if opened { self.listener = listener }
        isOpen = opened
        return opened
    }

    /// Stops listening and takes the socket file away. Agents connected now are still answered until they hang up.
    public func close() {
        listener?.stop()
        listener = nil
        isOpen = false
    }

    deinit { listener?.stop() }

    /// The command an agent is given to reach this app, as a line for a shell: its own program, with `--mcp`. For a
    /// configuration that takes the program and its arguments apart, use `commandArguments`.
    public nonisolated static var command: String {
        commandArguments.map(shellWord).joined(separator: " ")
    }

    /// The same command as a program and its arguments, as an agent's configuration file takes it (`command` and `args`).
    public nonisolated static var commandArguments: [String] {
        [Bundle.main.executablePath ?? "", relayFlag]
    }

    /// One word of a shell command: as it is when it's plain, in single quotes when a shell would read it as anything else.
    nonisolated static func shellWord(_ word: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+=:@%")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plain.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// What the app's program is started with to relay for an agent.
    public nonisolated static let relayFlag = "--mcp"

    // MARK: One agent

    /// One agent, from hello to hanging up. On a thread of its own, since reading waits.
    private nonisolated static func serve(_ connection: AgentConnection, door: AgentDoor, helper: String?) {
        let id = UUID()
        // Before anything is read: which program this is can't change, and the agent's first line needs it.
        let origin = AgentPeer.origin(ofSocket: connection.fd, helper: helper)
        let session = DispatchQueue.main.sync {
            MainActor.assumeIsolated { door.session(id, program: origin.program, signer: origin.signer, signedAs: origin.signedAs) }
        }
        connection.read { line in
            let message = AgentMessage(line)
            // The main queue runs these in the order they came, and the hello is dealt with there and then. So whatever
            // follows it finds the agent known, though each request after that is answered in its own time.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { session.take(message) { connection.send($0) } }
            }
        }
        Task { @MainActor in door.agents.left(id) }
    }

    /// The conversation with one agent, as a connection has it: from a program the system named, the user asked about it,
    /// and each call it makes answered only as far as the user allowed.
    @_spi(Diagnostics)
    public func session(_ id: UUID = UUID(), program: String, signer: String?, signedAs: String? = nil) -> AgentSession {
        let session = AgentSession(host)
        let agents = agents, host = host
        var identity: AgentIdentity?
        func known(as name: String) -> AgentIdentity {
            let named = AgentIdentity(name: Self.shown(name), program: program, signer: signer, signedAs: signedAs)
            if let before = identity, before.key != named.key { agents.left(id) }
            identity = named
            agents.arrived(id, named)
            return named
        }
        // The name is the agent's own word, so it's made fit to show. The rest was read from the system when it connected.
        session.onHello = { name, _ in _ = known(as: name) }
        session.call = { [self] tool, arguments in
            // One that calls without having said its name is known by its program, which isn't its own word, and asked about
            // like any other: it never gets answers unasked, and it's never turned away for a hello that went missing.
            let identity = identity ?? known(as: AgentIdentity(name: "", program: program, signer: signer, signedAs: signedAs).programName)
            switch await agents.mayAnswer(identity, patience: patience) {
            case true?: break
            case false?: return .failure(AgentFailure("The user didn't allow this agent to use \(host.name)."))
            case nil:
                return .failure(
                    AgentFailure(
                        "Waiting for the user to allow this agent. \(host.name) is asking in its window: ask the user to answer there, then try again."
                    ))
            }
            if host.tools.first(where: { $0.name == tool })?.selects == true, !agents.maySelect(identity) {
                let place = host.accessSettingsLocation.map { ", " + $0 } ?? ""
                return .failure(AgentFailure("The user allowed this agent to look only. They can change that in \(host.name)\(place)."))
            }
            let call = AgentCall(tool: tool, arguments: arguments, agent: identity)
            do {
                let reply = try await answer(call)
                agents.used(identity, describe(call))
                return .success(reply)
            } catch let failure as AgentFailure {
                return .failure(failure)
            } catch {
                return .failure(AgentFailure("\(host.name) couldn't answer that."))
            }
        }
        return session
    }

    /// An agent's own word for itself, made fit to show to the user: one line, nothing unprintable or written to mislead (a
    /// line break, a change of writing direction), and not long.
    nonisolated static func shown(_ name: String) -> String {
        let unprintable = CharacterSet.controlCharacters.union(.newlines)
        let line = String(String.UnicodeScalarView(name.unicodeScalars.map { unprintable.contains($0) ? " " : $0 }))
        let words = line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return words.isEmpty ? "An agent" : String(words.prefix(80))
    }

    /// What an agent asked for, in a line for the list of what agents did: the tool, then what it was given that's words or
    /// a number, by name. A list is said by how long it is and its first. Long words are cut in the middle, and the line
    /// is cut at its end: an agent can send megabytes, and the list is for reading.
    public nonisolated static func describe(_ call: AgentCall) -> String {
        func word(_ value: Any) -> String? {
            switch value {
            case let text as String:
                return clipped(text, to: longestWord)
            case let number as NSNumber:
                let isFlag = CFGetTypeID(number) == CFBooleanGetTypeID()
                return isFlag ? (number.boolValue ? "true" : "false") : "\(number)"
            default:
                return nil
            }
        }
        var said: [String] = []
        for key in call.arguments.keys.sorted() {
            switch call.arguments[key] {
            case let list as [Any]:
                guard let first = list.first else { continue }
                switch (list.count, word(first)) {
                case (1, let one?): said.append(one)
                case (let count, let one?): said.append("\(count) \(key), first \(one)")
                case (let count, nil): said.append("\(count) \(key)")
                }
            case let value?:
                if let one = word(value) { said.append("\(key) \(one)") }
            case nil:
                continue
            }
        }
        let line = said.isEmpty ? call.tool : call.tool + ": " + said.joined(separator: ", ")
        return line.count > longestLine ? line.prefix(longestLine - 1) + "…" : line
    }

    /// As much of one thing an agent gave as a line of the list says, and as long as the line gets.
    nonisolated static let longestWord = 120, longestLine = 300

    /// A text no longer than `limit`, on one line: a long one keeps its start and its end around an ellipsis, as a path
    /// is read by both.
    nonisolated static func clipped(_ text: String, to limit: Int) -> String {
        var line = text
        if text.utf8.count > limit {
            let head = (limit - 1) / 2
            guard text.count > limit else { return oneLine(text) }
            line = text.prefix(head) + "…" + text.suffix(limit - 1 - head)
        }
        return oneLine(line)
    }

    private nonisolated static func oneLine(_ text: String) -> String {
        text.contains(where: \.isNewline) ? String(text.map { $0.isNewline ? " " : $0 }) : text
    }
}

/// A count kept from any thread: how many of something are in use, up to a limit.
private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// Takes one, unless `limit` are taken already.
    func take(upTo limit: Int) -> Bool {
        lock.withLock {
            guard count < limit else { return false }
            count += 1
            return true
        }
    }

    func give() {
        lock.withLock { count -= 1 }
    }
}
