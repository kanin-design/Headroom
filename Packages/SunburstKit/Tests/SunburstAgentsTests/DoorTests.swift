import Darwin
import XCTest
@testable @_spi(Diagnostics) import SunburstAgents

/// The door as an app opens it: an agent connects, the user is asked, and each call is answered as far as the user allowed.
@MainActor
final class DoorTests: XCTestCase {
    private func call(_ session: AgentSession, _ id: Int, _ tool: String, _ arguments: [String: Any] = [:]) async throws -> [String: Any]? {
        Lines.object(await session.handle(Lines.message(id, "tools/call", ["name": tool, "arguments": arguments])))
    }

    private func hello(_ session: AgentSession, _ name: String) async {
        _ = await session.handle(Lines.message(0, "initialize", ["clientInfo": ["name": name]]))
    }

    /// Over the socket, from hello to answer: the agent is asked about, waits for the user, and is answered as allowed.
    func testAnAgentAtTheDoorIsAnsweredOnlyAsTheUserAllowed() async throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let door = AgentDoor(TestPlace.host(folder)) { call in .json(["answered": call.tool]) }
        door.relayProgram = nil
        XCTAssertFalse(door.isOpen)
        XCTAssertTrue(door.open(), "the folder is made, and the door opens in it")
        defer { door.close() }
        XCTAssertTrue(door.isOpen)
        XCTAssertFalse(AgentDoor(TestPlace.host(folder)) { _ in .text("") }.open(), "a second copy of the app leaves the door to the first")

        let fd = try XCTUnwrap(AgentSocket.connect(to: door.host.socketPath))
        defer { close(fd) }
        let first = Task.detached { () -> String in
            Lines.write(fd, Lines.message(1, "initialize", ["clientInfo": ["name": "test-agent"]]), Lines.message(2, "tools/call", ["name": "look"]))
            return Lines.read(fd) + "\n" + Lines.read(fd)
        }
        for _ in 0..<150 where door.agents.requests.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let request = try XCTUnwrap(door.agents.requests.first, "the user is asked")
        XCTAssertEqual(request.identity.name, "test-agent")
        let own = try XCTUnwrap(AgentPeer.path(of: getpid()))
        XCTAssertEqual(request.identity.program, AgentPeer.program(ofPath: own), "the program is the one the system says connected")
        XCTAssertEqual(door.agents.connected.map(\.identity.name), ["test-agent"])
        door.agents.answer(request, .lookOnly)

        let answers = await first.value.split(separator: "\n").compactMap { Lines.object(Data($0.utf8)) }
        XCTAssertEqual(answers.first?["id"] as? Int, 1)
        XCTAssertEqual(Lines.text(of: answers.last), #"{"answered":"look"}"#, "the call waited for the user, then was answered")
        XCTAssertEqual(door.agents.activity.last?.what, "look")

        let second = Task.detached { () -> String in
            Lines.write(fd, Lines.message(3, "tools/call", ["name": "show", "arguments": ["path": "/x"]]))
            return Lines.read(fd)
        }
        let refused = Lines.object(Data(await second.value.utf8))
        XCTAssertEqual(Lines.isError(refused), true)
        XCTAssertEqual(Lines.text(of: refused), "The user allowed this agent to look only. They can change that in TestApp, under Agents in Settings.")

        close(fd)
        for _ in 0..<150 where !door.agents.connected.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(door.agents.connected.isEmpty, "an agent that hangs up is gone from the list")
        XCTAssertTrue(FileManager.default.fileExists(atPath: door.host.allowListFile.path), "and what the user allowed is written down")
        door.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: door.host.socketPath), "a closed door leaves no socket behind")
    }

    func testEachAnswerTheUserCanGiveIsWhatTheAgentIsTold() async throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let door = AgentDoor(TestPlace.host(folder)) { call in
            switch call.tool {
            case "look": return .json(["by": call.agent.name])
            default: throw AgentFailure("Nothing to show.")
            }
        }
        door.patience = .milliseconds(50)
        let agent = door.session(program: "/Applications/Test.app", signer: nil)
        await hello(agent, "Test Agent")

        let waiting = try await call(agent, 1, "look")
        XCTAssertEqual(Lines.text(of: waiting), "Waiting for the user to allow this agent. TestApp is asking in its window: ask the user to answer there, then try again.")
        XCTAssertEqual(Lines.isError(waiting), true)

        door.agents.answer(try XCTUnwrap(door.agents.requests.first), .allow)
        let looked = try await call(agent, 2, "look")
        XCTAssertEqual(Lines.text(of: looked), #"{"by":"Test Agent"}"#, "the app is told who called")
        let failed = try await call(agent, 3, "show")
        XCTAssertEqual(Lines.text(of: failed), "Nothing to show.", "an app's own failure is the agent's answer")
        XCTAssertEqual(Lines.isError(failed), true)
        XCTAssertEqual(door.agents.activity.last?.what, "look", "only what was answered is in the list of what agents did")

        let stranger = door.session(program: "/opt/stranger", signer: nil)
        await hello(stranger, "Stranger")
        door.agents.answer(try XCTUnwrap(door.agents.requests.first { $0.identity.name == "Stranger" }), .deny)
        let denied = try await call(stranger, 4, "look")
        XCTAssertEqual(Lines.text(of: denied), "The user didn't allow this agent to use TestApp.")
    }

    func testAnAppThatCantAnswerSaysSo() async throws {
        struct Broken: Error {}
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let door = AgentDoor(TestPlace.host(folder)) { _ in throw Broken() }
        let agent = door.session(program: "/Applications/Test.app", signer: nil)
        await hello(agent, "Test Agent")
        door.agents.answer(try XCTUnwrap(door.agents.requests.first), .allow)
        let broken = try await call(agent, 1, "look")
        XCTAssertEqual(Lines.text(of: broken), "TestApp couldn't answer that.")
    }

    /// One that calls without saying hello is known by its program, and asked about like any other.
    func testAnAgentThatNeverSaidHelloIsKnownByItsProgram() async throws {
        let door = AgentDoor(TestPlace.host()) { _ in .text("ok") }
        door.patience = .milliseconds(30)
        let agent = door.session(program: "/opt/homebrew/bin/codex", signer: nil)
        _ = try await call(agent, 1, "look")
        XCTAssertEqual(door.agents.requests.map(\.identity.name), ["codex"])
        let long = door.session(program: "/Applications/Test.app", signer: nil)
        await hello(long, String(repeating: "x", count: 300))
        XCTAssertEqual(door.agents.requests.last?.identity.name.count, 80, "a name is the agent's own word, so it's kept short")
    }

    func testAToolsCallIsDescribedByWhatItWasGiven() {
        let agent = AgentIdentity(name: "a", program: "/p", signer: nil)
        XCTAssertEqual(AgentDoor.describe(AgentCall(tool: "chart_summary", agent: agent)), "chart_summary")
        XCTAssertEqual(AgentDoor.describe(AgentCall(tool: "zoom", arguments: ["node": 12, "why": "big"], agent: agent)), "zoom: node 12, why big")
        XCTAssertEqual(AgentDoor.describe(AgentCall(tool: "light", arguments: ["nodes": [3, 4, 5]], agent: agent)), "light: 3 nodes, first 3")
        XCTAssertEqual(AgentDoor.describe(AgentCall(tool: "light", arguments: ["nodes": [3], "more": ["x": 1]], agent: agent)), "light: 3")
        let parsed = try! JSONSerialization.jsonObject(with: Data(#"{"to_root":true,"node":1}"#.utf8)) as! [String: Any]
        XCTAssertEqual(AgentDoor.describe(AgentCall(tool: "chart_zoom_out", arguments: parsed, agent: agent)), "chart_zoom_out: node 1, to_root true")
    }

    /// The door takes nothing off the disk: the one file its code removes is the socket it made, and only when it is a
    /// socket. What the app's tools do is the app's.
    func testTheDoorsCodeRemovesNothingButItsSocket() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SunburstAgents")
        // Every Swift file, in the folder and any folder in it: the documentation beside the code isn't code.
        let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 8)
        let removes = ["unlink(", "Darwin.remove(", "removefile(", "rmdir(", "removeItem(", "trashItem(", "moveItem(", "replaceItem", "rename(", "performClick"]
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
            for call in removes {
                let allowed = file.lastPathComponent == "AgentSocket.swift" && call == "unlink(" ? 1 : 0
                XCTAssertEqual(code.components(separatedBy: call).count - 1, allowed, "\(file.lastPathComponent) calls \(call)")
            }
        }
        let socket = try String(contentsOf: sources.appendingPathComponent("AgentSocket.swift"), encoding: .utf8)
        XCTAssertTrue(socket.contains("S_IFSOCK"), "and that one removes only a socket")
    }

    /// An agent can send megabytes; the list of what agents did is for reading.
    func testTheListOfWhatAgentsDidStaysShort() {
        let agent = AgentIdentity(name: "a", program: "/p", signer: nil)
        func said(_ arguments: [String: Any]) -> String { AgentDoor.describe(AgentCall(tool: "look", arguments: arguments, agent: agent)) }
        XCTAssertEqual(said(["path": "/Users/me/Films", "deep": true, "limit": 5]), "look: deep true, limit 5, path /Users/me/Films")
        let long = "/start/" + String(repeating: "x", count: 1_000_000) + "/end.mov"
        let line = said(["path": long])
        XCTAssertLessThanOrEqual(line.count, AgentDoor.longestLine)
        XCTAssertTrue(line.hasPrefix("look: path /start/xxx") && line.hasSuffix("xxx/end.mov"), "a long path keeps its start and its end")
        XCTAssertEqual(said(["nodes": [4, 9, 12]]), "look: 3 nodes, first 4")
        XCTAssertEqual(said(["nodes": [["a": 1], ["b": 2]]]), "look: 2 nodes", "what isn't a word or a number is only counted")
        XCTAssertEqual(said(["note": "one\ntwo"]), "look: note one two")
        XCTAssertLessThanOrEqual(said(Dictionary(uniqueKeysWithValues: (0..<40).map { ("key\($0)", String(repeating: "y", count: 100)) })).count, AgentDoor.longestLine)
    }

    func testTheCommandIsQuotedForAShell() {
        XCTAssertEqual(AgentDoor.shellWord("/Applications/Map.app/Contents/MacOS/Map"), "/Applications/Map.app/Contents/MacOS/Map")
        XCTAssertEqual(AgentDoor.shellWord("/Applications/My Map.app/Contents/MacOS/Map"), "'/Applications/My Map.app/Contents/MacOS/Map'")
        XCTAssertEqual(AgentDoor.shellWord("/Apps/$HOME \"it's\"/Map"), "'/Apps/$HOME \"it'\\''s\"/Map'")
        XCTAssertEqual(AgentDoor.commandArguments.last, "--mcp")
        XCTAssertEqual(AgentDoor.command, AgentDoor.commandArguments.map(AgentDoor.shellWord).joined(separator: " "))
    }

    /// A door that's let go without `close()` stops listening and takes its socket file with it.
    func testADoorLetGoStopsListening() throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        var door: AgentDoor? = AgentDoor(TestPlace.host(folder)) { _ in .text("") }
        door?.relayProgram = nil
        XCTAssertEqual(door?.open(), true)
        let path = try XCTUnwrap(door?.host.socketPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        door = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertNil(AgentSocket.connect(to: path))
    }

    /// A client that asks, doesn't read its answers and then hangs up its sending side is let go, not kept as connected
    /// behind a write that waits for it.
    func testAClientThatStopsReadingAndHangsUpIsLetGo() async throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let door = AgentDoor(TestPlace.host(folder)) { _ in .text("ok") }
        door.relayProgram = nil
        XCTAssertTrue(door.open())
        defer { door.close() }
        let fd = try XCTUnwrap(AgentSocket.connect(to: door.host.socketPath))
        defer { close(fd) }
        Lines.write(fd, Lines.message(1, "initialize", ["clientInfo": ["name": "stall"]]))
        for _ in 0..<150 where door.agents.connected.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(door.agents.connected.count, 1)
        let list = Lines.message(2, "tools/list")
        await Task.detached {
            for _ in 0..<400 { Lines.write(fd, list) }
        }.value
        // The answers fill both 8 KB buffers, so the next write waits; then the client hangs up its sending side.
        try await Task.sleep(for: .seconds(1))
        shutdown(fd, SHUT_WR)
        for _ in 0..<100 where !door.agents.connected.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(door.agents.connected.isEmpty)
    }

    /// The name is the agent's to choose, and it's shown to the user: it's kept to one printable line.
    func testAnAgentsNameIsMadeFitToShow() {
        XCTAssertEqual(AgentDoor.shown("Claude Code"), "Claude Code")
        XCTAssertEqual(AgentDoor.shown("Trusted\n\nAllow me\tnow"), "Trusted Allow me now")
        XCTAssertEqual(AgentDoor.shown("abc\u{202E}txt.exe\u{0}"), "abc txt.exe", "nothing that turns the writing around, and nothing unprintable")
        XCTAssertEqual(AgentDoor.shown("  \n "), "An agent")
        XCTAssertEqual(AgentDoor.shown(String(repeating: "é", count: 500)).count, 80)
    }

    /// One connection more than the door keeps is hung up on, and there's room again when one leaves.
    func testOnlySoManyAgentsAreConnectedAtOnce() async throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let door = AgentDoor(TestPlace.host(folder)) { _ in .text("ok") }
        door.relayProgram = nil
        XCTAssertTrue(door.open())
        defer { door.close() }
        let path = door.host.socketPath
        func greeted(_ fd: Int32) async -> Bool {
            await Task.detached {
                Lines.write(fd, Lines.message(1, "ping"))
                return !Lines.read(fd).isEmpty
            }.value
        }
        var kept: [Int32] = []
        defer { kept.forEach { close($0) } }
        for _ in 0..<AgentDoor.mostConnections {
            let fd = try XCTUnwrap(AgentSocket.connect(to: path))
            kept.append(fd)
            let answered = await greeted(fd)
            XCTAssertTrue(answered)
        }
        let extra = try XCTUnwrap(AgentSocket.connect(to: path))
        let turnedAway = await greeted(extra)
        XCTAssertFalse(turnedAway, "one too many is hung up on")
        close(extra)
        close(kept.removeLast())
        var answered = false
        for _ in 0..<50 where !answered {
            try await Task.sleep(for: .milliseconds(40))
            let fd = try XCTUnwrap(AgentSocket.connect(to: path))
            answered = await greeted(fd)
            if answered { kept.append(fd) } else { close(fd) }
        }
        XCTAssertTrue(answered, "one left, so there's room for another")
    }

    /// An agent that hangs up halfway through a line is let go, and the half line is nothing.
    func testAClientThatHangsUpMidLineIsLetGo() async throws {
        let folder = TestPlace.folder()
        defer { TestPlace.remove(folder) }
        let answered = Flag()
        let door = AgentDoor(TestPlace.host(folder)) { _ in
            answered.value = true
            return .text("ok")
        }
        door.relayProgram = nil
        XCTAssertTrue(door.open())
        defer { door.close() }
        let fd = try XCTUnwrap(AgentSocket.connect(to: door.host.socketPath))
        Lines.write(fd, Lines.message(1, "initialize", ["clientInfo": ["name": "half"]]))
        for _ in 0..<150 where door.agents.connected.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(door.agents.connected.count, 1)
        door.agents.answer(try XCTUnwrap(door.agents.requests.first), .allow)
        let half = Array(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"lo"#.utf8)
        _ = half.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
        for _ in 0..<150 where !door.agents.connected.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(door.agents.connected.isEmpty)
        XCTAssertFalse(answered.value, "half a call is no call")
    }

    /// Whatever arrives on a line, the answer is a JSON-RPC error or nothing: never a crash, never a call.
    func testLinesThatArentRequestsAreErrorsOrNothing() async throws {
        let called = Flag()
        let door = AgentDoor(TestPlace.host()) { _ in
            called.value = true
            return .text("ok")
        }
        let session = door.session(program: "/Applications/Test.app", signer: nil)
        let deep = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
        let lines: [Data] = [
            Data("[]".utf8), Data("5".utf8), Data("\"words\"".utf8), Data("null".utf8), Data("{}".utf8), Data(deep.utf8),
            Data([0xFF, 0xFE, 0x00, 0x7B]), Data(#"{"jsonrpc":"2.0","id":{"a":1},"method":"ping"}"#.utf8),
            Data(#"{"jsonrpc":"2.0","id":[1,2],"method":"tools/call","params":"look"}"#.utf8),
            Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":["look"],"arguments":5}}"#.utf8),
            Data(#"{"jsonrpc":"1.0","id":8,"method":"tools/list"}"#.utf8), Data(#"{"jsonrpc":"2.0","id":9,"method":42}"#.utf8),
            Data(#"{"jsonrpc":"2.0","id":1e999,"method":"ping"}"#.utf8),
        ]
        for line in lines {
            guard let reply = await session.handle(line) else { continue }
            let answer = try XCTUnwrap(Lines.object(reply), "an answer is always a JSON object")
            XCTAssertEqual(answer["jsonrpc"] as? String, "2.0")
            XCTAssertTrue(answer["error"] != nil || answer["result"] != nil)
        }
        XCTAssertFalse(called.value)
        XCTAssertTrue(door.agents.requests.isEmpty, "and nothing of it is put to the user")
    }
}
