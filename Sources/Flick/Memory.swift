import Foundation

/// What Flick knows for good: a plain text file the user can read and edit. It is read again before every task.
struct Memory {
    struct Fact: Equatable { let text: String; let asked: Bool }
    static let most = 100, long = 240
    static let file: URL = ProcessInfo.processInfo.environment["FLICK_MEMORY"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Flick/Memory.txt")

    private static let asked = "You asked me to remember", noticed = "I picked this up"
    static let blank = """
    What Flick remembers
    Change or delete any line, or add your own starting with "- ". Flick reads this before every task.

    \(asked)

    \(noticed)

    """

    private var lines: [String]
    private(set) var facts: [Fact] = []

    init() { self.init((try? String(contentsOf: Memory.file, encoding: .utf8)) ?? Memory.blank) }
    init(_ text: String) { lines = text.components(separatedBy: "\n"); read() }

    private mutating func read() {
        var mine = true
        facts = []
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t == Memory.noticed { mine = false } else if t == Memory.asked { mine = true }
            else if t.hasPrefix("- "), t.count > 2 { facts.append(Fact(text: String(t.dropFirst(2)), asked: mine)) }
        }
    }

    /// What Claude reads. Numbered, so it can point at one.
    var text: String {
        facts.isEmpty ? "" : "your long-term memory (written to the user, so \"you\" and \"your\" in it mean the user):\n" + facts.enumerated().map { "m\($0 + 1) \($1.text.prefix(Memory.long))\n" }.joined() + "\n"
    }

    /// True for "Crest, not Safari" when asked about Safari: opening it without thinking would break a rule.
    func warns(about app: String) -> Bool {
        let p = #"(?i)\b(says?|said|means?|not|never|don't|avoid|instead of|rather than|calls?|asks?)\b(\W+\w+){0,2}\W+"# + NSRegularExpression.escapedPattern(for: app) + #"\b"#
        return facts.contains { $0.text.range(of: p, options: .regularExpression) != nil }
    }

    mutating func add(_ raw: String, asked: Bool) throws {
        let t = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -\"“”"))
        guard !t.isEmpty else { throw Miss("there was nothing to remember") }
        guard !Memory.secret(t) else { throw Miss("passwords, codes and card numbers are never saved. Tell the user") }
        guard t.count <= Memory.long else { throw Miss("too long to remember, keep it under \(Memory.long) characters") }
        if facts.contains(where: { $0.text.caseInsensitiveCompare(t) == .orderedSame }) { return }
        if facts.count >= Memory.most {
            // Things Flick picked up make room for new ones. What the user asked for never disappears by itself.
            guard let old = facts.first(where: { !$0.asked }) else { throw Miss("memory is full. The user can delete lines from the menu bar, under What I remember") }
            remove(old)
        }
        let head = asked ? Memory.asked : Memory.noticed
        if !lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == head }) { lines += ["", head] }
        var at = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == head }! + 1
        while at < lines.count, lines[at].trimmingCharacters(in: .whitespaces).hasPrefix("- ") { at += 1 }
        lines.insert("- " + t, at: at)
        read()
    }

    mutating func remove(_ f: Fact) {
        if let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "- " + f.text }) { lines.remove(at: i); read() }
    }

    var raw: String { lines.joined(separator: "\n") }

    func save() throws {
        do {
            try FileManager.default.createDirectory(at: Memory.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try raw.write(to: Memory.file, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Memory.file.path)
        } catch { throw Miss("the memory file could not be written") }
    }

    /// A second lock behind Claude's own rule.
    static func secret(_ t: String) -> Bool {
        t.range(of: #"(?i)\b(password|passcode|passphrase|pin|pin code|cvv|cvc|api key|secret key|seed phrase|recovery code)( (for|to|of|on) [^:=]{1,50}?)?\s*(is|=|:)\s*\S"#, options: .regularExpression) != nil
            || t.range(of: #"\d(?:[ -]?\d){14,}"#, options: .regularExpression) != nil
            || t.range(of: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,}"#, options: .regularExpression) != nil
            || t.range(of: #"\b(sk|pk|ghp|xox[a-z])[-_][A-Za-z0-9_-]{12,}"#, options: .regularExpression) != nil
    }
}
