import XCTest
@testable import SunburstAgents

private let claude = AgentIdentity(name: "Test Agent", program: "/Applications/Test.app", signer: "Developer ID Application: Test (ABCDE12345)")

/// The user's answer to an agent that asks, and what's remembered of it.
@MainActor
final class AccessTests: XCTestCase {
    private func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
    }

    /// Waits, up to 2 s, until a call just started has got as far as `test`: on a busy machine one yield isn't enough.
    private func until(_ test: () -> Bool) async {
        for _ in 0..<1000 where !test() { try? await Task.sleep(for: .milliseconds(2)) }
    }

    func testNothingIsAnsweredUntilYouAllow() async {
        let agents = Agents(file: nil)
        let id = UUID()
        agents.arrived(id, claude)
        XCTAssertEqual(agents.requests.map(\.identity), [claude], "a new agent is put to you")
        XCTAssertEqual(agents.standing(of: claude), .asking)
        agents.arrived(UUID(), claude)
        XCTAssertEqual(agents.requests.count, 1, "once, however many times it connects")

        async let waiting = agents.mayAnswer(claude)
        await until { agents.waitingCalls == 1 }
        agents.answer(agents.requests[0], .allow)
        let allowed = await waiting
        XCTAssertEqual(allowed, true)
        XCTAssertTrue(agents.requests.isEmpty)
        let again = await agents.mayAnswer(claude)
        XCTAssertEqual(again, true, "and it isn't asked about again")
        XCTAssertEqual(agents.activity.last?.what, "Allowed")
    }

    func testAnAgentYouTurnDownGetsNothingAndIsntAskedAboutAgain() async {
        let agents = Agents(file: nil)
        agents.arrived(UUID(), claude)
        agents.answer(agents.requests[0], .deny)
        let answer = await agents.mayAnswer(claude)
        XCTAssertEqual(answer, false)
        agents.arrived(UUID(), claude)
        XCTAssertTrue(agents.requests.isEmpty)
        XCTAssertTrue(agents.allowed.isEmpty)
        XCTAssertEqual(agents.standing(of: claude), .refused)
    }

    func testTheSameNameFromAnotherProgramIsAnotherAgent() async {
        let agents = Agents(file: nil)
        agents.arrived(UUID(), claude)
        agents.answer(agents.requests[0], .allow)
        var other = claude
        other.program = "/tmp/pretender"
        other.signer = nil
        XCTAssertEqual(agents.standing(of: other), .asking, "a name is only the agent's word for itself")
        agents.arrived(UUID(), other)
        XCTAssertEqual(agents.requests.map(\.identity), [other])
        var resigned = claude
        resigned.signer = "Developer ID Application: Someone Else (ZZZZZ99999)"
        XCTAssertEqual(agents.standing(of: resigned), .asking, "nor is a program signed by someone else")
    }

    func testNoAnswerInTimeIsNoAnswerNotANo() async {
        let agents = Agents(file: nil)
        agents.arrived(UUID(), claude)
        let answer = await agents.mayAnswer(claude, patience: .milliseconds(50))
        XCTAssertNil(answer)
        XCTAssertEqual(agents.requests.count, 1, "the question is still there for you")
    }

    func testAnAgentThatLeavesTakesItsQuestionWithIt() async {
        let agents = Agents(file: nil)
        let id = UUID()
        agents.arrived(id, claude)
        async let waiting = agents.mayAnswer(claude)
        await until { agents.waitingCalls == 1 }
        agents.left(id)
        let answer = await waiting
        XCTAssertNil(answer)
        XCTAssertTrue(agents.requests.isEmpty)
        XCTAssertTrue(agents.connected.isEmpty)
    }

    func testWhatYouAllowedIsRememberedUntilYouRemoveIt() async throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let agents = Agents(file: file)
        agents.arrived(UUID(), claude)
        agents.answer(agents.requests[0], .allow)
        agents.used(claude, "overview")
        let next = Agents(file: file)
        XCTAssertEqual(next.allowed.map(\.identity), [claude], "the next time the app opens, it's still allowed")
        XCTAssertNotNil(next.allowed.first?.lastUsed)

        next.remove(next.allowed[0])
        XCTAssertEqual(next.standing(of: claude), .asking)
        async let waiting = next.mayAnswer(claude, patience: .milliseconds(50))
        await until { !next.requests.isEmpty }
        XCTAssertEqual(next.requests.map(\.identity), [claude], "removed, it has to ask again")
        _ = await waiting
        XCTAssertTrue(Agents(file: file).allowed.isEmpty)
    }

    func testAnAgentAllowedToLookOnlyCantSelectUntilYouSaySo() async throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let agents = Agents(file: file)
        agents.arrived(UUID(), claude)
        agents.answer(agents.requests[0], .lookOnly)
        let mayLook = await agents.mayAnswer(claude)
        XCTAssertEqual(mayLook, true)
        XCTAssertFalse(agents.maySelect(claude))
        agents.setMaySelect(agents.allowed[0], true)
        XCTAssertTrue(agents.maySelect(claude))
        XCTAssertEqual(Agents(file: file).allowed.map(\.maySelect), [true])

        var stranger = claude
        stranger.name = "Someone else"
        XCTAssertFalse(agents.maySelect(stranger), "one you never answered about can do neither")

        // One allowed before agents could select: it was allowed to look, and that's what it keeps.
        let old = #"[{"identity":{"name":"Old","program":"/Applications/Old.app"},"allowed":0}]"#
        try Data(old.utf8).write(to: file)
        let before = Agents(file: file)
        XCTAssertEqual(before.allowed.map(\.identity.name), ["Old"])
        XCTAssertEqual(before.allowed.map(\.maySelect), [false])
    }

    /// The file the app wrote before the door moved into this package reads the same: agents allowed then stay allowed.
    func testTheListIsSavedAsItAlwaysWas() throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let saved = #"[{"identity":{"name":"Claude","program":"/Applications/Claude.app","signer":"Developer ID Application: Anthropic"},"allowed":784000000,"lastUsed":784000100,"maySelect":true}]"#
        try Data(saved.utf8).write(to: file)
        let agents = Agents(file: file)
        XCTAssertEqual(agents.allowed.count, 1)
        XCTAssertEqual(agents.allowed[0].identity.programName, "Claude")
        XCTAssertEqual(agents.allowed[0].allowed, Date(timeIntervalSinceReferenceDate: 784_000_000))
        XCTAssertTrue(agents.allowed[0].maySelect)
        agents.setMaySelect(agents.allowed[0], false)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertEqual(Set(written[0].keys), ["identity", "allowed", "lastUsed", "maySelect"], "and written with the same names")
        XCTAssertEqual(written[0]["allowed"] as? Double, 784_000_000)
        XCTAssertEqual((written[0]["identity"] as? [String: Any])?["signer"] as? String, "Developer ID Application: Anthropic")
        XCTAssertEqual(written[0]["maySelect"] as? Bool, false)
    }

    func testWhatAgentsDidIsKeptToTheLastFewHundred() {
        let agents = Agents(file: nil)
        for i in 0..<(Agents.longestActivity + 20) { agents.note(claude, "call \(i)") }
        XCTAssertEqual(agents.activity.count, Agents.longestActivity)
        XCTAssertEqual(agents.activity.first?.what, "call 20")
        XCTAssertEqual(agents.activity.last?.agent, "Test Agent")
    }

    /// When an agent last asked is written down at most once a minute, and still written down when it asks all the time.
    func testWhenAnAgentLastAskedIsWrittenDownOnceAMinute() throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let agents = Agents(file: file)
        agents.arrived(UUID(), claude)
        agents.answer(agents.requests[0], .allow)
        func saved() -> Date? { Agents(file: file).allowed.first?.lastUsed }
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        agents.used(claude, "look", at: start)
        XCTAssertEqual(saved(), start)
        agents.used(claude, "look", at: start + 30)
        XCTAssertEqual(saved(), start, "not twice in a minute")
        agents.used(claude, "look", at: start + 61)
        XCTAssertEqual(saved(), start + 61, "a minute after it was last written down, however lately it asked")
        agents.used(claude, "look", at: start + 90)
        agents.used(claude, "look", at: start + 125)
        XCTAssertEqual(saved(), start + 125)
    }

    // MARK: Which program

    private let signer = "Developer ID Application: Test (ABCDE12345)"

    private func signed(_ name: String = "Test Agent", at program: String, as signedAs: String = "com.example.agent ABCDE12345") -> AgentIdentity {
        AgentIdentity(name: name, program: program, signer: signer, signedAs: signedAs)
    }

    /// An update puts a signed program at a new path, and often under a new file name. It's the same agent.
    func testASignedProgramIsTheSameAgentWhereverItIs() {
        let agents = Agents(file: nil)
        agents.arrived(UUID(), signed(at: "/Users/me/Library/agent/2.1.325/a1b2/agent.app"))
        agents.answer(agents.requests[0], .allow)
        let updated = signed(at: "/Users/me/Library/agent/2.1.330/c3d4/agent.app")
        XCTAssertEqual(agents.standing(of: updated), .allowed)
        agents.arrived(UUID(), updated)
        XCTAssertTrue(agents.requests.isEmpty, "and isn't asked about again")
        XCTAssertEqual(agents.standing(of: signed(at: "/Users/me/.local/share/agent/versions/2.1.331")), .allowed)
        XCTAssertEqual(agents.standing(of: signed(at: "/Applications/Other.app", as: "com.example.agent ZZZZZ99999")), .asking, "another developer's isn't")
        XCTAssertEqual(agents.standing(of: signed(at: "/Applications/Other.app", as: "com.example.other ABCDE12345")), .asking, "nor another program of theirs")
        XCTAssertEqual(agents.standing(of: signed("Another Name", at: "/Users/me/Library/agent/2.1.330/c3d4/agent.app")), .asking)
    }

    /// Approvals saved by path, one for each version that was allowed, become the one approval they were meant as.
    func testApprovalsSavedByPathAreKeptForTheSignedProgram() throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func saved(_ name: String, _ program: String, _ signer: String?, allowed: Date, maySelect: Bool, lastUsed: Date? = nil) -> AllowedAgent {
            var one = AllowedAgent(identity: AgentIdentity(name: name, program: program, signer: signer), allowed: allowed, maySelect: maySelect)
            one.lastUsed = lastUsed
            return one
        }
        let before = [
            saved("Test Agent", "/Users/me/Library/agent/2.1.325/a1b2/agent.app", signer, allowed: day, maySelect: false, lastUsed: day + 500),
            saved("Unsigned", "/opt/tool", nil, allowed: day + 10, maySelect: true),
            saved("Test Agent", "/Users/me/Library/agent/2.1.326/e5f6/agent.app", signer, allowed: day + 100, maySelect: true, lastUsed: day + 200),
            saved("Test Agent", "/Users/me/Library/agent/2.1.326/e5f6/other.app", signer, allowed: day + 150, maySelect: true),
        ]
        try JSONEncoder().encode(before).write(to: file)

        let agents = Agents(file: file)
        XCTAssertEqual(agents.allowed.count, 4)
        let now = signed(at: "/Users/me/Library/agent/2.1.330/c3d4/agent.app")
        agents.arrived(UUID(), now)
        XCTAssertTrue(agents.requests.isEmpty, "the agent allowed at its old paths isn't asked about at its new one")
        XCTAssertEqual(agents.allowed.map(\.identity.program),
                       ["/Users/me/Library/agent/2.1.330/c3d4/agent.app", "/opt/tool", "/Users/me/Library/agent/2.1.326/e5f6/other.app"],
                       "one entry in place of one for each version; a program of another name is left as it was")
        let kept = try XCTUnwrap(agents.allowed.first)
        XCTAssertEqual(kept.identity, now)
        XCTAssertEqual(kept.allowed, day + 100, "as the user last decided")
        XCTAssertTrue(kept.maySelect)
        XCTAssertEqual(kept.lastUsed, day + 500)
        XCTAssertEqual(Agents(file: file).allowed, agents.allowed, "and it's written down that way")
        XCTAssertEqual(agents.standing(of: signed(at: "/Users/me/Library/agent/2.1.326/e5f6/other.app", as: "com.example.other ABCDE12345")), .asking,
                       "what's left by path isn't matched by path any more: its program is asked about once")
    }

    /// The name is the agent's own to choose: turned down, its program isn't asked about under another.
    func testDontAllowHoldsForTheProgramWhateverItCallsItself() {
        let agents = Agents(file: nil)
        let pest = AgentIdentity(name: "Pest", program: "/tmp/pest", signer: nil)
        agents.arrived(UUID(), pest)
        agents.answer(agents.requests[0], .deny)
        var again = pest
        again.name = "Pest 2"
        agents.arrived(UUID(), again)
        XCTAssertTrue(agents.requests.isEmpty)
        XCTAssertEqual(agents.standing(of: again), .refused)
        XCTAssertEqual(agents.standing(of: AgentIdentity(name: "Pest", program: "/tmp/other", signer: nil)), .asking, "another program is another matter")
    }

    /// One question for a program at a time, and five waiting in all; the rest come as those are answered.
    func testOnlySoManyQuestionsWaitAtOnce() {
        let agents = Agents(file: nil)
        let twoNames = (1...2).map { AgentIdentity(name: "Name \($0)", program: "/tmp/many", signer: nil) }
        for identity in twoNames { agents.arrived(UUID(), identity) }
        XCTAssertEqual(agents.requests.map(\.identity.name), ["Name 1"], "one program, one question")
        for n in 1...8 { agents.arrived(UUID(), AgentIdentity(name: "Agent", program: "/tmp/program-\(n)", signer: nil)) }
        XCTAssertEqual(agents.requests.count, Agents.mostRequests)
        agents.answer(agents.requests[0], .allow)
        XCTAssertEqual(agents.requests.count, Agents.mostRequests, "an answer makes room for the next")
        XCTAssertTrue(agents.requests.contains { $0.identity.name == "Name 2" }, "the same program's other name is asked about once the first is answered")
        while let next = agents.requests.first { agents.answer(next, .lookOnly) }
        XCTAssertEqual(agents.allowed.count, 10, "and every one of them gets its question in the end")
    }

    /// An agent connected twice is asked about once, and the question stays while either is there to hear the answer.
    func testAQuestionStaysWhileOneOfAnAgentsConnectionsIsLeft() async {
        let agents = Agents(file: nil)
        let first = UUID(), second = UUID()
        agents.arrived(first, claude)
        agents.arrived(second, claude)
        XCTAssertEqual(agents.requests.count, 1)
        async let waiting = agents.mayAnswer(claude)
        await until { agents.waitingCalls == 1 }
        agents.left(first)
        XCTAssertEqual(agents.requests.count, 1, "the other is still waiting for it")
        XCTAssertEqual(agents.waitingCalls, 1)
        agents.left(second)
        XCTAssertTrue(agents.requests.isEmpty, "nobody is left to hear the answer")
        let answer = await waiting
        XCTAssertNil(answer, "and the call that waited is told there was none")
    }
}
