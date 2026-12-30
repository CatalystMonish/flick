import Foundation

/// Finds the steps of a sentence that are already certain while the user is still saying the rest: "open Chrome and go to..."
/// Only steps that hurt nobody if the sentence turns out differently: opening, a new tab, scrolling. Never typing, clicking, closing or sending.
struct Early {
    /// One step, written the way Claude writes them, so the same code runs it.
    struct Step: Equatable { let line: String, says: String; var app = "" }

    private(set) var fired: [Step] = []
    private var last: Step?
    /// Text already given to Claude for a head start.
    private(set) var asked = false

    /// New steps to run now. `still` means the words haven't changed for a moment.
    mutating func feed(_ text: String, front: String?, still: Bool = false) -> [Step] {
        let (steps, _) = Early.read(text, front: front, ended: still)
        // The live words can change under us. What was done stays done, and only the same beginning may go on.
        guard steps.count > fired.count, Array(steps.prefix(fired.count)) == fired else { last = nil; return [] }
        let next = steps[fired.count]
        // Heard the same way twice before anything happens.
        guard still || last == next else { last = next; return [] }
        last = nil
        fired.append(next)
        return [next]
    }

    /// A finished part that begins like a request but needs Claude: "go to my GitHub profile and".
    mutating func wantsClaude(_ text: String, front: String?) -> Bool {
        guard !asked else { return false }
        let (steps, rest) = Early.read(text, front: front, ended: false)
        guard let first = rest.first, steps.count == fired.count, Early.starts.contains(first), rest.count > 2,
              let cut = rest.firstIndex(where: Early.joins.contains), cut > 1, rest.count > cut + 1 else { return false }
        asked = true
        return true
    }

    /// True if these steps were all there was to it, so Claude isn't needed.
    static func covers(_ goal: String, _ done: [Step], front: String?) -> Bool {
        let (steps, rest) = read(goal, front: front, ended: true)
        return rest.isEmpty && !steps.isEmpty && steps.map(\.line) == done.map(\.line)
    }

    // MARK: Reading

    static let joins: Set<String> = ["and", "then", ",", ";", "."]
    /// Words that begin a request which only looks at things or goes somewhere.
    static let starts: Set<String> = [
        "open", "launch", "start", "show", "find", "search", "google", "look", "go", "visit", "head", "navigate", "bring", "pull", "get", "switch", "jump", "take",
        "check", "read", "watch", "play", "load", "browse", "view", "see", "scroll", "list", "see", "compare", "summarize", "summarise", "explain", "tell", "what", "what's", "which", "where", "who", "how",
    ]
    private static let fill: Set<String> = [
        "flick", "click", "slick", "hey", "ok", "okay", "so", "um", "uh", "please", "can", "could", "would", "will", "you", "just", "now", "bro", "bruh", "yo", "alright", "well", "first", "also", "quickly", "i", "want", "to", "need", "let's", "lets", "like",
    ]
    private static let sites: [String: String] = [
        "youtube": "youtube.com", "gmail": "mail.google.com", "google": "google.com", "github": "github.com", "reddit": "reddit.com", "twitter": "x.com", "linkedin": "linkedin.com",
        "instagram": "instagram.com", "facebook": "facebook.com", "wikipedia": "wikipedia.org", "googledocs": "docs.google.com", "googledrive": "drive.google.com", "googlemaps": "maps.google.com",
        "googlecalendar": "calendar.google.com", "googlesheets": "sheets.google.com", "chatgpt": "chatgpt.com", "hackernews": "news.ycombinator.com", "producthunt": "producthunt.com",
        "stackoverflow": "stackoverflow.com", "netflix": "netflix.com", "twitch": "twitch.tv", "pinterest": "pinterest.com", "tiktok": "tiktok.com", "krillion": "krillion.io",
    ]
    /// Apps whose names are also ordinary words for something inside another app.
    private static let vague: Set<String> = ["settings", "systemsettings", "systempreferences", "preview", "home", "shortcuts", "tips", "clock", "contacts", "photos", "books", "weather", "news", "stocks", "ten", "shut", "stats", "more"]
    static func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    private static let apps: [String: String] = {
        var m: [String: String] = [:]
        for (k, u) in Apps.all { m[bare(k)] = u.deletingPathExtension().lastPathComponent }
        return m
    }()
    private static let browsers: Set<String> = Set(Screen.browsers.map { $0.deletingPathExtension().lastPathComponent })

    /// The steps it is sure of, from the front, and the words it stopped at.
    static func read(_ text: String, front: String?, ended: Bool) -> (steps: [Step], rest: [String]) {
        var w: [String] = []
        for raw in text.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ") {
            var t = String(raw), tail: String?
            while let c = t.last, ".,;!?".contains(c) { tail = c == "," || c == ";" ? "," : "."; t.removeLast() }
            // The live listener sometimes writes the first word twice.
            if !t.isEmpty, t != w.last { w.append(t) }
            if let tail { w.append(tail) }
        }
        var steps: [Step] = [], browser = front.flatMap { browsers.contains($0) ? $0 : nil }
        while true {
            while let f = w.first, fill.contains(f) || joins.contains(f) { w.removeFirst() }
            guard !w.isEmpty, let (step, used) = one(w, browser) else { return (steps, w) }
            // Finished once the sentence goes on with something else.
            guard used < w.count ? joins.contains(w[used]) : ended else { return (steps, w) }
            steps.append(step)
            if browsers.contains(step.app) { browser = step.app }
            w.removeFirst(used)
        }
    }

    private static func one(_ w: [String], _ browser: String?) -> (Step, Int)? {
        func at(_ i: Int) -> String { i < w.count ? w[i] : "" }
        var i = 0
        let verb: String
        switch w[0] {
        case "open", "launch", "start", "visit": verb = w[0]; i = 1; if at(1) == "up" { i = 2 }
        case "switch", "go", "head", "navigate", "jump": guard ["to", "over"].contains(at(1)) else { return nil }; verb = w[0]; i = at(1) == "over" ? 3 : 2
        case "bring", "pull": guard at(1) == "up" else { return nil }; verb = w[0]; i = 2
        case "new": verb = "new"; i = 0
        case "scroll":
            var j = 1
            if at(j) == "all" { j += 1 }
            if at(j) == "the" { j += 1 }
            if at(j) == "way" { j += 1 }
            if at(j) == "to" { j += 1; if at(j) == "the" { j += 1 }; guard ["top", "bottom"].contains(at(j)) else { return nil }; return (Step(line: "scroll \(at(j))", says: "Scrolling to the \(at(j))"), j + 1) }
            guard ["up", "down"].contains(at(j)) else { return nil }
            let way = at(j), more = ["a", "bit"].contains(at(j + 1)) ? (at(j + 2) == "bit" || at(j + 2) == "little" ? 2 : 0) : 0
            return (Step(line: "scroll \(way)", says: "Scrolling \(way)"), j + 1 + more)
        default: return nil
        }
        if ["a", "the", "my"].contains(at(i)) { i += 1 }
        if at(i) == "new", ["tab", "window"].contains(at(i + 1)) || at(i + 1) == "browser" && at(i + 2) == "tab" {
            let long = at(i + 1) == "browser", tab = long || at(i + 1) == "tab"
            // In an app without tabs this could be anything.
            guard browser != nil, verb == "open" || verb == "new" || verb == "start" else { return nil }
            return (Step(line: tab ? "key cmd+t" : "key cmd+n", says: tab ? "Opening a new tab" : "Opening a new window"), i + (long ? 3 : 2))
        }
        guard verb != "new", i < w.count else { return nil }
        // The longest name that fits: "google docs" before "google".
        for n in stride(from: min(4, w.count - i), through: 1, by: -1) {
            let part = w[i..<i + n]
            guard !part.contains(where: joins.contains) else { continue }
            let key = bare(part.joined())
            var end = i + n
            if verb != "go", verb != "visit", verb != "head", verb != "navigate", let app = apps[key], !vague.contains(key) {
                if ["app", "browser", "application", "window"].contains(at(end)) { end += 1 }
                return (Step(line: "open \(app)", says: "Opening \(app)", app: app), end)
            }
            let word = part.joined()
            let page = sites[key] ?? (n == 1 && word.range(of: #"^([a-z0-9-]+\.)+(com|org|net|io|dev|app|ai|co|in|de|uk|studio|tv|me|xyz|gg|so|edu|gov)(/\S*)?$"#, options: .regularExpression) != nil ? word : nil)
            if let page {
                var b = browser
                if at(end) == "in" || at(end) == "on" || at(end) == "with" {
                    guard let m = (1...3).reversed().first(where: { end + $0 < w.count && browsers.contains(apps[bare(w[(end + 1)...(end + $0)].joined())] ?? "") }) else { return nil }
                    b = apps[bare(w[(end + 1)...(end + m)].joined())]; end += m + 1
                }
                // Which browser to use may be something Claude knows from the memory.
                guard let b else { return nil }
                return (Step(line: "open https://\(page) in \(b)", says: "Opening \(page)", app: b), end)
            }
        }
        return nil
    }
}
