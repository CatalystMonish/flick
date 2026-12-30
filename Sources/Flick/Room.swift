import Foundation

/// Cuts a never-ending microphone into utterances. Speech is whatever stands out from the usual noise of the room.
struct Room {
    enum Event { case quiet, began, nothing, ended([Float], loud: Float, held: Bool) }

    private var ring: [Float] = []       // the moment before speech, so first syllables survive
    private var said: [Float] = []
    private var floor: Float = 0.004
    private var over = 0, under = 0      // samples in a row above and below the line
    private var speaking = false, held = false
    private let rate = 16000

    mutating func feed(_ chunk: [Float]) -> Event {
        let v = Voice.loud(chunk[...])
        // The floor drops quickly and rises slowly, so talking doesn't raise it.
        floor = v < floor ? floor * 0.7 + v * 0.3 : min(0.05, floor * (speaking ? 1.0004 : 1.004) + 0.000002)
        let line = max(0.007, floor * 3)

        if !speaking {
            ring += chunk
            if ring.count > rate * 4 / 10 { ring.removeFirst(ring.count - rate * 4 / 10) }
            over = v > line ? over + chunk.count : 0
            guard over > rate / 10 || held else { return .quiet }
            speaking = true; under = 0; said = ring; ring = []
            return .began
        }
        said += chunk
        under = v < line * 0.75 ? under + chunk.count : 0
        // A held key keeps it open. Otherwise a very short silence ends it. If the user goes on, Voice puts the parts together.
        if !held, under > rate * 30 / 100 || said.count > rate * 20 { return end() }
        return .quiet
    }

    /// What is being said right now, or nothing.
    var current: [Float] { speaking ? said : [] }
    var length: Int { speaking ? said.count : 0 }

    mutating func hold() { held = true }
    mutating func cut() -> Event {
        if speaking { return end() }
        held = false
        return .quiet
    }

    private mutating func end() -> Event {
        let was = held
        let keep = under > rate * 3 / 10 ? Array(said.dropLast(under - rate * 3 / 10)) : said
        speaking = false; held = false; over = 0; under = 0; said = []
        guard keep.count > rate / 2 else { return .nothing }
        // Loudness of the loud half: pauses shouldn't make a near voice look far away.
        let parts = stride(from: 0, to: keep.count, by: 800).map { Voice.loud(keep[$0..<min($0 + 800, keep.count)]) }.sorted(by: >)
        let top = parts.prefix(max(1, parts.count / 2))
        return .ended(keep, loud: top.reduce(0, +) / Float(top.count), held: was)
    }
}

/// Decides on this Mac who a sentence was meant for. Ordinary conversation stops here and is never sent anywhere.
struct Gate {
    enum Verdict: Equatable {
        case command(String)     // said to Flick by name, or with the key held
        case maybe(String)       // sounds like a command. Claude has the last word
        case answer(String), yes, no, stop, sleep, awake
        case ignore
    }
    enum Moment { case idle, working, asking, confirming, justAnswered }

    /// How loud the user usually is, learned from sentences that used the name.
    private(set) var near: Float = 0
    /// The user is alone and wants everything obeyed, with or without the name.
    var all = false

    mutating func judge(_ text: String, loud: Float, held: Bool = false, _ now: Moment) -> Verdict {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(where: \.isLetter) else { return .ignore }
        if let rest = Gate.unname(t) ?? (held ? t : nil) {
            near = near == 0 ? loud : near * 0.7 + loud * 0.3
            let r = Gate.plain(rest)
            if r.isEmpty { return .awake }
            if now == .working, Gate.stops(rest) { return .stop }
            if Gate.match(r, #"^(stop listening|go to sleep|sleep|good ?bye|bye|turn (yourself )?off|that's all|that is all)$"#) { return .sleep }
            if Gate.match(r, Gate.halt) { return .stop }
            if now == .confirming { if Gate.match(r, Gate.agree) { return .yes }; if Gate.match(r, Gate.refuse) { return .no } }
            return now == .asking ? .answer(rest) : .command(rest)
        }
        // While it works, any way of saying stop is a stop, whoever says it. That is always the safe guess.
        if now == .working, Gate.stops(t) { return .stop }
        if all {
            let r = Gate.plain(t)
            // Sounds people make while thinking, and what Whisper writes for a breath.
            if Gate.match(r, #"^(h+m+|m+|u+h+|u+m+|a+h+|o+h+|e+r+m*|you|so|and|thank you( so much| very much)?|thanks( for watching)?|thank you for watching)$"#) { return .ignore }
            if Gate.match(r, #"^(stop listening|go to sleep)$"#) { return .sleep }
            if Gate.match(r, Gate.halt) { return .stop }
            if now == .confirming {
                if Gate.match(r, Gate.agree) { return .yes }
                if Gate.match(r, Gate.refuse) { return .no }
                // "No, make it Friday" is new orders. Anything else isn't about the question, so the question stays.
                return Gate.match(r, #"^(no|nope|nah|not|wait|actually|instead|but)\b"#) || Gate.match(r, Gate.orders) ? .command(t) : .ignore
            }
            return now == .asking ? .answer(t) : .command(t)
        }
        // A voice much quieter than the user's is someone further away, or a television.
        if near > 0, loud < near * 0.4 { return .ignore }
        let r = Gate.plain(t)
        switch now {
        case .confirming:
            // "Yes" alone could come from anyone in the room, so agreeing takes the name or the return key.
            return Gate.match(r, Gate.refuse) || Gate.match(r, Gate.halt) ? .no : .ignore
        case .asking:
            if Gate.match(r, Gate.halt) { return .stop }
            // Long talk is a conversation. Short talk may be the answer, and Claude is told it was only overheard.
            return r.split(separator: " ").count <= 12 ? .answer("(overheard, ask again if it doesn't fit) " + t) : .ignore
        // "Click stop" while it works is far more likely to be "Flick, stop". Stopping is always the safe guess.
        case .working where Gate.match(r, Gate.halt) || Gate.match(r, #"^(click|slick|flip) (stop|cancel|wait)$"#): return .stop
        case .justAnswered where r.split(separator: " ").count <= 14: return .maybe(t)
        default: return Gate.match(r, Gate.orders) ? .maybe(t) : .ignore
        }
    }

    /// "Flick, open Safari" and "open Safari, Flick" give "open Safari". "Flick through the photos" is not a name.
    static func unname(_ t: String) -> String? {
        let n = #"(flick|flik|flic|flicks|flix|fleck|fligg?|fli+eg|fleek|flik+)"#
        for p in [#"^((hey|hi|ok|okay|so|and|um|yo|no|yes),?\s+)?\#(n)\b(?!\s+(through|it|the|a|that|this|my)\b)[\s,.!?:;-]*"#, #"[\s,.]+\#(n)[\s.!?]*$"#] {
            if let r = t.range(of: p, options: [.regularExpression, .caseInsensitive]) {
                var out = t; let lead = String(t[r]).lowercased()
                out.removeSubrange(r)
                // Keep a leading yes or no: "Yes, Flick" is an answer.
                for w in ["yes", "no"] where lead.hasPrefix(w) { out = out.isEmpty ? w : w + ", " + out }
                return out.trimmingCharacters(in: .whitespaces)
            }
        }
        // Whisper sometimes writes the name as a word that sounds like it, set off by a comma.
        let like = "(click|flip|flake|flag|blake|slick|slig|flicker)"
        if let r = t.range(of: #"^((hey|ok|okay),?\s+)?\#(like)[,.!]\s+(?=\w)"#, options: [.regularExpression, .caseInsensitive]) {
            let rest = String(t[r.upperBound...])
            return match(plain(rest), orders) || match(plain(rest), halt) ? rest : nil
        }
        if let r = t.range(of: #"[,.]\s+\#(like)[.!]*$"#, options: [.regularExpression, .caseInsensitive]) {
            let rest = String(t[..<r.lowerBound])
            return match(plain(rest), orders) || match(plain(rest), halt) ? rest : nil
        }
        return nil
    }

    static func plain(_ t: String) -> String {
        t.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .,!?…-"))
    }
    static func match(_ t: String, _ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }

    /// "Bro stop", "no no, stop it", "that's wrong, stop playing". Not "stop the music" or "don't stop".
    static func stops(_ t: String) -> Bool {
        let last = t.lowercased().replacingOccurrences(of: "’", with: "'").split { ".,!?;".contains($0) }.map { $0.split(separator: " ").map(String.init) }.last { !$0.isEmpty } ?? []
        let stop: Set<String> = ["stop", "stopp", "cancel", "abort", "halt", "quit"]
        let fill: Set<String> = ["it", "that", "this", "playing", "now", "bro", "bruh", "no", "nah", "please", "flick", "click", "slick", "wait", "everything", "the", "game", "task", "doing", "hey", "ok",
                                 "okay", "man", "dude", "just", "yo", "i", "said", "you", "can", "could", "right", "there", "here", "all", "and", "oh", "yeah", "krillion"]
        return last.contains(where: stop.contains) && last.allSatisfy { stop.contains($0) || fill.contains($0) }
    }

    static let halt = #"^(stop|stop it|stop that|cancel|cancel that|never ?mind|abort|hold on|wait|wait stop)$"#
    /// "Yeah, send it please" is as much a yes as "yes". "Yes, he said" is not.
    static let agree = #"^(yes|yeah|yep|yup|sure|ok|okay|alright|do it|go ahead|go for it|confirm|send it)([,. ]+(yes|yeah|yep|sure|ok|okay|please|do|it|that|this|send|post|go|ahead|for|now|confirm|thanks|bro|man))*$"#
    static let refuse = #"^(no|nope|nah|don't|do not|not (now|yet))([,. ]+(no|nope|don't|do|not|thanks|thank|you|please|stop|send|post|it|that|this|now|yet|bro|man))*$"#
    static let orders = #"^((ok|okay|so|and|now|then|please|also|actually|alright),?\s+)*((can|could|would|will) you (please )?|i (want|need) you to |let's |please )?(open|close|quit|launch|start|search|look up|find|google|go (to|back)|scroll|click|press|tap|select|type|write|draft|reply|send|email|message|delete|remove|rename|move|copy|paste|save|download|play|pause|skip|next|previous|turn (on|off|up|down)|switch|set|show|hide|make|create|add|new|check|read|summari[sz]e|translate|tell me|what's (on|in) (my|the) (screen|page|calendar|inbox)|mute|unmute|undo|redo|zoom|highlight|label|circle|clear|explain|drag|minimi[sz]e|maximi[sz]e|fill|book|order|buy|remind|remember|forget|refresh|reload|take a (note|screenshot))\b"#
}
