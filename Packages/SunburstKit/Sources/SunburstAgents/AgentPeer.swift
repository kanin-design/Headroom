import Darwin
import Foundation
import Security

/// Who an agent says it is, and which program is on the other end. The name is the agent's own word. The program and who
/// signed it are read from the system when the agent connects.
///
/// What this is good for: an agent the user hasn't allowed gets nothing, and an agent they allowed is recognised again.
/// What it isn't: a wall against other software the user runs. A program running as the user can start an allowed
/// program and speak through it, or change the saved list, so an approval says which agents the user chose, not that
/// nothing else on the Mac could reach the app.
public struct AgentIdentity: Codable, Hashable, Sendable {
    /// What the agent calls itself.
    public var name: String
    /// The program that started it: an app, or a command-line tool by its path.
    public var program: String
    /// Who signed that program, as their certificate says it, when Apple vouches for the certificate.
    public var signer: String?
    /// What the program is signed as, when Apple vouches for who signed it: its signing identifier and its developer's team,
    /// such as "com.example.agent ABCDE12345". It's the same from one version of the program to the next and wherever the
    /// program is installed, so an approval is remembered by it. Nil for a program that isn't signed, or is signed with a
    /// certificate anyone can make.
    public var signedAs: String?

    /// An agent by its own name and the program the system named. `signedAs` is nil for a program Apple doesn't vouch for.
    public init(name: String, program: String, signer: String?, signedAs: String? = nil) {
        self.name = name
        self.program = program
        self.signer = signer
        self.signedAs = signedAs
    }

    /// The program apart from the name the agent gives itself: what it's signed as, or for one that isn't signed, where it
    /// is and who its signature names.
    public var programKey: String {
        signedAs.map { "signed:" + $0 } ?? [program, signer ?? ""].joined(separator: "\n")
    }

    /// What an approval is remembered by: the agent's name and its program. A signed program stays the same agent when it's
    /// updated or moved; one that isn't signed is a different agent at another path.
    public var key: String { name + "\n" + programKey }

    /// The program as you'd say it: Claude for `/Applications/Claude.app`; for a signed tool the last word of what it's
    /// signed as, since its file is often named for its version; otherwise the file's name.
    public var programName: String {
        let last = (program as NSString).lastPathComponent
        if last.hasSuffix(".app") { return String(last.dropLast(4)) }
        if let word = signedAs?.split(separator: " ").first?.split(separator: ".").last { return String(word) }
        return last
    }

    /// Where it comes from, as the user is told: "Started by Claude. Signed by Developer ID Application: …".
    public var origin: String {
        "Started by \(programName). " + (signer.map { "Signed by \($0)." } ?? "Not signed by a known developer.")
    }

    /// Whether an approval saved before programs were remembered by what they're signed as is for this agent: the same
    /// name, the same signer and a program file of the same name, wherever it was then.
    func isMeant(by saved: AgentIdentity) -> Bool {
        guard signedAs != nil, saved.signedAs == nil, let signer, saved.signer == signer, saved.name == name else { return false }
        return (saved.program as NSString).lastPathComponent == (program as NSString).lastPathComponent
    }
}

/// What the system knows about the process at the other end of a connection.
enum AgentPeer {
    /// The process that opened this connection.
    static func pid(ofSocket fd: Int32) -> pid_t? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    /// The file a process is running.
    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The process that started this one.
    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_ppid > 1 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// The app a file is part of, or the file itself.
    static func program(ofPath path: String) -> String {
        guard let end = path.range(of: ".app/") else { return path }
        return String(path[..<end.lowerBound]) + ".app"
    }

    /// Programs that only pass a command on: the one that matters is the one that started them.
    private static let goBetweens: Set<String> = ["sh", "bash", "zsh", "dash", "env", "nohup"]

    /// The program behind a connection, and the process to ask about its signature. The app's own relay only passes lines
    /// on, so the agent is whatever started it; anything else that connects is the agent itself.
    static func program(behind peer: pid_t, helper: String?) -> (pid: pid_t, path: String)? {
        guard let own = path(of: peer) else { return nil }
        guard let helper, own == helper else { return (peer, program(ofPath: own)) }
        var at = peer
        for _ in 0..<8 {
            guard let above = parent(of: at), let file = path(of: above) else { break }
            at = above
            if file == helper || goBetweens.contains((file as NSString).lastPathComponent) { continue }
            return (above, program(ofPath: file))
        }
        return nil
    }

    /// Who signed the program a process is running and what it's signed as, when its signature holds and Apple vouches for
    /// the certificate: Apple's own, a Developer ID, the App Store's or a development certificate. A signature made with any
    /// other certificate names whoever its maker chose, so it counts as none.
    static func signature(of pid: pid_t) -> (signer: String, signedAs: String)? {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        var fromApple: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString("anchor apple generic" as CFString, [], &fromApple) == errSecSuccess, let fromApple,
            SecCodeCheckValidity(code, [], fromApple) == errSecSuccess
        else { return nil }
        var onDisk: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(onDisk, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let facts = info as? [String: Any], let identifier = facts[kSecCodeInfoIdentifier as String] as? String,
            let certificates = facts[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certificates.first,
            let signer = SecCertificateCopySubjectSummary(leaf) as String?
        else { return nil }
        // Apple's own programs have no team; everyone else's do.
        let team = facts[kSecCodeInfoTeamIdentifier as String] as? String
        return (signer, team.map { identifier + " " + $0 } ?? identifier)
    }

    /// Everything about the agent behind a connection that doesn't come from the agent: the program, who signed it and what
    /// it's signed as. Reading a signature takes a moment for a large app, so this is for the connection's own thread.
    ///
    /// The system names the process at the other end by its number, read when the connection is accepted, and keeps no
    /// record of the program it was when it connected. So this says which program holds that number now: see
    /// `AgentIdentity` for what that's good for.
    static func origin(ofSocket fd: Int32, helper: String?) -> (program: String, signer: String?, signedAs: String?) {
        guard let peer = pid(ofSocket: fd), let behind = program(behind: peer, helper: helper) else { return ("Unknown program", nil, nil) }
        let signature = signature(of: behind.pid)
        return (behind.path, signature?.signer, signature?.signedAs)
    }
}
