import CoreServices
import Foundation

/// Names Whisper can't know: your apps, and the people and projects in Flick's memory. It hears "Bambu" as "bamboo" until told.
/// Read on this Mac, given to Whisper on this Mac.
enum Names {
    /// The words any Whisper knows, so there is no need to spend room on them.
    private static let known = Set(((try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)) ?? "").lowercased().split(separator: "\n"))
    private static let newer: Set<Substring> = ["app", "apps", "email", "emails", "website", "wifi", "online", "ok", "okay", "tv", "url", "video", "videos", "google", "youtube", "chrome", "safari", "gmail", "bro", "nah", "playlist", "screenshot", "login"]
    static func plain(_ w: Substring) -> Bool {
        let l = w.lowercased()
        return known.contains(l[...]) || newer.contains(l[...]) || l.contains("'") || l.allSatisfy(\.isNumber)
            || ["s", "es", "ed", "d", "ing", "er"].contains { l.hasSuffix($0) && known.contains(l.dropLast($0.count)) }
            || l.hasSuffix("ing") && known.contains(l.dropLast(3) + "e") || l.hasSuffix("ies") && known.contains(l.dropLast(3) + "y")
    }

    /// Whisper has room for about 200 pieces of words, so the ones you are most likely to say come first.
    static func list(_ memory: Memory = Memory(), apps: [String] = used()) -> [String] {
        var out = ["Flick"]
        func add(_ n: String) {
            guard n.count > 2, n.count < 28, !out.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }),
                  !n.split(whereSeparator: { $0 == " " || $0 == "." }).allSatisfy(plain) else { return }
            // One letter away from an app of yours is that app, misheard once and remembered.
            guard !apps.contains(where: { $0 != n && near($0.lowercased(), n.lowercased()) }) else { return }
            out.append(n)
        }
        // Short names are the hardest to hear.
        apps.prefix(12).forEach(add)
        apps.filter { $0.count < 5 }.forEach(add)
        var told: [String: Int] = [:], order: [String] = []
        for f in memory.facts {
            for m in f.text.matches(of: #/[\s("“]([A-Z][\p{L}\d]*[\p{L}\d](?:\s[A-Z]\p{L}+)?)|\b([a-z\d-]+\.(?:com|io|app|dev|studio|ai))\b/#) {
                let n = String(m.1 ?? m.2 ?? "")
                if told[n] == nil { order.append(n) }
                told[n, default: 0] += 1
            }
        }
        order.enumerated().sorted { (told[$0.element]!, -$0.offset) > (told[$1.element]!, -$1.offset) }.forEach { add($0.element) }
        apps.forEach(add)
        return out
    }

    private static func near(_ a: String, _ b: String) -> Bool {
        guard abs(a.count - b.count) <= 1, a != b else { return false }
        let start = zip(a, b).prefix { $0 == $1 }.count, end = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
        return start + end >= max(a.count, b.count) - 1
    }

    /// What the user put on this Mac, last used first. Apple's own apps are words Whisper already knows.
    static func used() -> [String] {
        var out: [(name: String, at: Date)] = []
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".app") {
                let item = MDItemCreate(nil, "\(dir)/\(f)" as CFString)
                let at = item.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
                out.append((String(f.dropLast(4)), at ?? .distantPast))
            }
        }
        return out.sorted { $0.at > $1.at }.map(\.name)
    }
}

/// What Flick heard and what it took that for, so a wrong word can be looked up. Off unless switched on:
/// `defaults write com.catalystmeher.flick keepHeard -bool true`. Only the last 200 lines, only on this Mac.
enum Heard {
    static let file = Claude.home.appendingPathComponent("Heard.txt")
    static func note(_ text: String, _ took: String) {
        guard Claude.prefs.bool(forKey: "keepHeard"), !text.isEmpty else { return }
        var l = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        l.append("\(Date().formatted(date: .numeric, time: .standard))  \(took)  \(text.replacingOccurrences(of: "\n", with: " "))")
        try? l.suffix(200).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
