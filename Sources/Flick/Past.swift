import Foundation

/// The conversation so far. Lives in memory only and is gone when Flick quits.
struct Past {
    struct Turn { let id: Int; var said: String; var result: String; var at: Date }
    static let most = 10, quiet: TimeInterval = 30 * 60

    private(set) var turns: [Turn] = []
    private var next = 0

    /// Starts a request. Until it ends it counts as unfinished, so a task cut off halfway is remembered as that.
    mutating func begin(_ said: String, now: Date = Date()) -> Int {
        fade(now)
        next += 1
        turns.append(Turn(id: next, said: Past.short(said), result: "(not finished)", at: now))
        if turns.count > Past.most { turns.removeFirst(turns.count - Past.most) }
        return next
    }
    mutating func add(_ id: Int, _ more: String) { change(id) { $0.said = Past.short($0.said + " " + more, 700) } }
    mutating func end(_ id: Int, _ result: String, now: Date = Date()) { change(id) { $0.result = Past.short(result); $0.at = now } }
    mutating func drop(_ id: Int) { turns.removeAll { $0.id == id } }

    /// What Claude reads before a new goal. Empty at the start of a conversation.
    mutating func text(now: Date = Date()) -> String {
        fade(now)
        guard !turns.isEmpty else { return "" }
        return "earlier in this conversation, oldest first:\n" + turns.map { "user: \($0.said)\nyou: \($0.result)\n" }.joined() + "\n"
    }

    private mutating func fade(_ now: Date) {
        if let last = turns.last, now.timeIntervalSince(last.at) >= Past.quiet { turns = [] }
    }
    private mutating func change(_ id: Int, _ f: (inout Turn) -> Void) {
        if let i = turns.firstIndex(where: { $0.id == id }) { f(&turns[i]) }
    }
    private static func short(_ t: String, _ n: Int = 400) -> String {
        let one = t.replacingOccurrences(of: "\n", with: " ")
        return one.count > n ? one.prefix(n) + "…" : one
    }
}
