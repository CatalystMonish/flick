import AppKit

/// Goal in, actions out. Reads the window, streams Claude's reply and runs each line as it lands.
@MainActor
final class Agent {
    var speed: Claude.Speed = .balanced
    var guarded = true
    /// Called with what is happening now.
    var onStep: (String) -> Void = { _ in }
    /// Asks the user something. Returns nil for no.
    var onAsk: (_ question: String, _ yesNo: Bool) async -> String? = { _, _ in nil }
    var log: (String) -> Void = { _ in }

    private var ready: Talk?
    /// The stronger model, warmed up as soon as a task sounds like it needs it.
    private var strong: Talk?
    private var peek: Task<Snapshot?, Never>?
    private var past = Past()
    private var current = 0, doing = ""
    /// True if this task put something in the long-term memory.
    private(set) var saved = false

    /// Said while a task is running: "no, the other one". Claude hears it at the next step.
    private var extra: [String] = []
    /// `sure` is false for something overheard. Claude may use it, but it isn't kept in the conversation.
    func steer(_ t: String, also: String = "", sure: Bool = true) {
        hush = .distantPast
        extra.append((sure ? t : "(overheard, may not be meant for you) " + t) + (also.isEmpty ? "" : " (another listener heard: “\(also)”)"))
        if sure { past.add(current, "Then: " + t); told.append(t) }
    }
    /// Everything the user added to this task, for a new conversation that takes over.
    private var told: [String] = []
    private func added() -> String {
        defer { extra = [] }
        return "the user just added: \(extra.joined(separator: " "))\nNothing after your last step was run. If this corrects or changes the task, do it now, and keep to it for the rest of the task. If it is for afterwards, finish this first, then do it. If it isn't about you, carry on."
    }

    /// Set when the user closed or left the page Flick was working on. That is the clearest way of saying stop.
    private var left = false
    private var live: Talk?
    /// The page as Flick last saw it, or nothing while its own step may be changing it.
    private var seen: Snapshot?
    private var acting = Date.distantPast

    private func check() throws {
        try Task.checkCancellation()
        if left { throw Miss("You left the page I was working on, so I stopped.") }
    }

    /// Only looks when the user has touched something, so it costs nothing the rest of the time.
    private func leaving() async {
        guard !left, let s = seen, Hands.userLast() > s.at else { return }
        for _ in 0..<2 {
            let now = await Task.detached(priority: .userInitiated) { s.app.isTerminated ? nil : Screen.read(s.app) }.value
            // Flick moved on by itself in the meantime.
            guard seen?.at == s.at else { return }
            if let now, !s.gone(now) { return }
            try? await Task.sleep(for: .milliseconds(120))
        }
        guard seen?.at == s.at else { return }
        log("  the user left the page")
        left = true
        live?.close()
    }

    // MARK: While the user is still talking

    private var ahead: [String] = [], failed = false
    /// A second conversation, in case the head start is still thinking when the sentence is over.
    private var spare: Talk?, heading = false, headed = false
    private var going: Task<Void, Never>?
    /// What the Mac's own dictation heard, if it was something else.
    var second = ""

    /// Runs a step that is certain before the sentence is over. One after the other, and never two at once.
    func early(_ line: String) {
        let before = going
        going = Task { [weak self] in
            await before?.value
            guard let self, !Task.isCancelled, let act = Act(line) else { return }
            await self.ahead(act, line)
        }
    }

    private func ahead(_ act: Act, _ line: String) async {
        let t = Date()
        do {
            var snap: Snapshot?
            if case .open = act {} else { snap = await Task.detached(priority: .userInitiated) { Screen.front().map { Screen.read($0) } }.value }
            try await perform(act, &snap, { $0 }, false)
            ahead.append(line); peek = nil
            log("  early: \(line)  (\(ms(t)))")
        } catch { failed = true; log("  early: \(line)  FAILED: \((error as? Miss)?.why ?? "\(error)")") }
    }

    /// Gives the fast model the first half of a sentence, so it can start on it. It may only open, look and scroll.
    func headStart(_ words: String) {
        standby()
        guard let s = ready else { return }
        let before = going, memory = Memory(), earlier = past.text(), t0 = Date()
        spare?.close(); spare = Claude.open(speed); heading = true; headed = false
        going = Task { [weak self] in
            await before?.value
            guard let self, !Task.isCancelled else { return }
            let snap = await Task.detached(priority: .userInitiated) { Screen.front().map { Screen.read($0) } }.value
            var text = memory.text + earlier + "still speaking. The words so far: “\(words)”\n"
            if !ahead.isEmpty { text += "already done: \(ahead.joined(separator: "; "))\n" }
            text += "now: \(Date().formatted(date: .complete, time: .shortened))\n\n" + (snap?.text ?? "(no app in front)")
            do {
                for try await raw in s.send(text, jpeg: nil) {
                    guard !Task.isCancelled else { return }
                    guard let act = Act(raw) else { continue }
                    headed = true
                    switch act {
                    case .open, .scroll, .until: log("  head start after \(ms(t0))"); await ahead(act, raw)
                    default: log("  held: \(raw)")
                    }
                }
            } catch { if !Task.isCancelled { failed = true } }
            heading = false
        }
    }

    /// Warms up the stronger model while the user is still explaining something that sounds hard.
    func brace(_ words: String) {
        guard speed == .auto, strong?.alive != true, Claude.hard(words) else { return }
        strong = Claude.open(.careful)
    }

    func dropEarly() { going?.cancel(); going = nil; ahead = []; failed = false; second = ""; spare?.close(); spare = nil; heading = false; headed = false }

    /// While the user is talking, the hands stay still for a moment. What they say may change everything.
    private var hush = Date.distantPast, hushed = Date.distantPast
    func quiet() {
        let now = Date()
        if now > hush { hushed = now }
        hush = min(now.addingTimeInterval(0.9), hushed.addingTimeInterval(5))
    }

    /// Keeps Claude ready between tasks while always listening.
    func standby() { if ready?.alive != true || ready?.speed != speed.first { ready?.close(); ready = Claude.open(speed) } }

    /// Runs on the key press: by the time the user has finished speaking, Claude and the window are both ready.
    func prepare() {
        Hands.learnLayout()
        if ready?.alive != true || ready?.speed != speed.first { ready?.close(); ready = Claude.open(speed) }
        peek = Task.detached(priority: .userInitiated) {
            guard let app = Screen.front() else { return nil }
            Screen.wake(app)
            return Screen.read(app)
        }
    }

    func cancelPrepare() { ready?.close(); ready = nil; peek = nil; strong?.close(); strong = nil; dropEarly() }

    /// Returns nil if Claude decides an overheard sentence was not meant for it.
    /// `known` is the answer if the steps that ran while the user was speaking were all there was to do.
    func run(_ goal: String, overheard: Bool = false, known: String? = nil) async throws -> String? {
        let earlier = past.text(), id = past.begin(goal)
        current = id; doing = ""; saved = false
        do {
            let r = try await go(goal, overheard, earlier, known)
            if let r { past.end(id, r) } else { past.drop(id) }
            return r
        } catch let first {
            // Cutting off Claude's reply is an error of its own. The reason for it is what counts.
            let error: Error = left && !Task.isCancelled ? Miss("You left the page I was working on, so I stopped.") : first
            let at = doing.isEmpty ? "" : " Last step: \(doing)."
            if overheard, doing.isEmpty { past.drop(id) }
            else if Task.isCancelled || error is CancellationError { past.end(id, "(the user stopped this before it was finished.\(at))") }
            else { past.end(id, "(this failed: \((error as? Miss)?.why ?? error.localizedDescription).\(at))") }
            throw error
        }
    }

    private func go(_ goal: String, _ overheard: Bool, _ earlier: String, _ known: String?) async throws -> String? {
        let t0 = Date()
        extra = []; told = []; left = false; seen = nil
        Hands.begin()
        let guardian = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)); await self?.leaving() } }
        defer { guardian.cancel(); seen = nil; live = nil }
        Hands.onWait = { Task { @MainActor [weak self] in self?.onStep("Waiting for you to pause"); self?.log("  waiting for the user to pause") } }
        let memory = Memory(), also = second
        // Nothing came of the head start yet, so don't wait for it.
        if heading, !headed, spare?.alive == true { going?.cancel(); ready?.close(); ready = spare; spare = nil; log("the head start was too late") }
        await going?.value
        let done = ahead, fine = !failed
        dropEarly()
        try check()
        if let known, fine, !done.isEmpty { log("done early \(ms(t0)): \(known)"); return known }
        // "Always use Crest instead of Safari" has to be read by Claude, so an app with a rule about it isn't opened blindly.
        if !overheard, let app = Apps.instant(goal), !memory.warns(about: app) {
            onStep("Opening \(app.capitalized)")
            _ = try await Task.detached { try await Apps.open(app) }.value
            cancelPrepare()
            log("instant \(ms(t0))")
            return "Opened \(app.capitalized)."
        }
        if ready == nil || peek == nil { prepare() }
        var starter = ready
        ready = nil
        // Hard from the start: the strong model does it, the fast one was only for the first steps.
        if speed == .auto, Claude.hard(goal), let big = strong?.alive == true ? strong : Claude.open(.careful) { starter?.close(); starter = big; strong = nil; log("strong model from the start") }
        guard var s = starter else { throw Miss("Claude Code isn't installed") }
        live = s
        defer { s.close(); strong?.close(); strong = nil }

        var snap = await peek?.value
        peek = nil
        var text = memory.text + earlier + Ink.shared.text + (overheard ? "overheard in the room, maybe not meant for you: \(goal)\n" : "goal: \(goal)\n")
        if !also.isEmpty { text += "another listener heard: “\(also)”\n" }
        if !done.isEmpty { text += "already done while the user was speaking: \(done.joined(separator: "; "))\n" }
        text += "now: \(Date().formatted(date: .complete, time: .shortened))\nrunning: "
        text += NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).joined(separator: ", ")
        let head = text
        if speed == .auto, s.speed == .fast { text += "\nIf this needs real thinking (strategy, judgement, comparing many things, writing something that matters), reply only with `strong`." }
        // What ran so far, for a model that takes over.
        var trail = done, rise = false, misses = 0
        var sent = 0
        var note = "", look = false, all = false, idle = 0, writing = false
        onStep("Thinking")

        // A game or a long list takes many steps. What ends a task that goes nowhere is doing the same thing again and again.
        var last = "", same = 0
        for turn in 1...Agent.most {
            try check()
            let site = Agent.host(snap), shown = snap, began = Date()
            var did: [String] = [], opened = false
            var jpeg: Data?
            // How a point on the picture becomes a point on the screen.
            var origin = snap?.frame.origin ?? .zero, scale: CGFloat = 1, whole = false
            if all, let p = await Screen.everything(near: snap?.frame) {
                jpeg = p.jpeg; scale = p.scale; origin = p.origin; whole = true
                text += "\n\n(the picture shows the whole screen)" + (snap.map { "\n\n" + $0.text } ?? "")
            } else if let sn = snap {
                // Text and picture together: ids to click exactly, and eyes for what has no text. It costs 0.3 s and saves the extra round of asking for a picture.
                // Something overheard gets its picture only once it turns out to be a request.
                if look || turn > 1 || !overheard || sn.items.count < 4, let p = await Screen.picture(sn, sharp: look) {
                    jpeg = p.jpeg; scale = p.scale; log("  picture \(p.jpeg.count / 1024) KB, \(ms(began))")
                } else if look { note += "\n(no picture: Screen Recording is off for Flick)" }
                text += (jpeg == nil ? "\n\n" : "\n\n(with a picture of this window)\n") + sn.text
            } else { text += "\n\n(no app in front)" }
            // Said while Claude was thinking or something was loading.
            if !extra.isEmpty { note += (note.isEmpty ? "" : "\n") + added(); log("  steered") }
            if !note.isEmpty { text = note + "\n" + text }
            note = ""; look = false; all = false
            let view = { (p: CGPoint) in CGPoint(x: origin.x + p.x / scale, y: origin.y + p.y / scale) }

            let asked = Date()
            sent += text.count + (jpeg == nil ? 0 : 6000)
            var first = true, acted = false, halted = false
            log("turn \(turn): \(snap?.items.count ?? 0) items read in \(snap?.ms ?? 0) ms")
            seen = snap
            for try await raw in s.send(text, jpeg: jpeg) {
                try check()
                // The next lines of a note, which should have been one line. Actions are always written in lower case.
                if writing, !halted, let c = raw.trimmingCharacters(in: .whitespaces).first, !c.isLowercase { Ink.shared.more(raw); continue }
                guard let act = Act(raw) else { if !raw.isEmpty { log("  ? \(raw)") }; continue }
                if first { first = false; log("  first action after \(ms(asked))") }
                if halted { continue }
                if !extra.isEmpty {
                    note = added()
                    acted = true; halted = true
                    log("  steered")
                    snap = await fresh(snap)
                    continue
                }
                let t = Date()
                writing = false
                did.append(raw)
                switch act {
                case .mark(let kind, let place, let words):
                    acted = true; doing = "Marking the screen"
                    onStep(doing)
                    do { try Ink.shared.mark(kind, place, words, in: snap, view: view, scale: scale); log("  \(raw)  (\(ms(t)))") }
                    catch let m as Miss {
                        log("  \(raw)  FAILED: \(m.why)")
                        note = "`\(raw)` failed: \(m.why). Nothing after it was run."; halted = true
                        snap = await fresh(snap)
                    }
                case .write(let side, let words):
                    acted = true; writing = true; doing = "Writing a note"
                    onStep(doing)
                    var at = side
                    if case .at(let p) = side { at = .at(view(p)) }
                    Ink.shared.write(words, at, near: snap?.frame)
                    past.add(current, "(you wrote on the screen: \(words))")
                    log("  \(raw)  (\(ms(t)))")
                case .clear: acted = true; Ink.shared.clear(); log("  clear")
                case .ignore:
                    if overheard { log("not meant for Flick, \(ms(t0))"); return nil }
                case .done(let a):
                    log("done \(ms(t0)): \(a)")
                    return a.isEmpty ? "Done." : a
                case .remember(let f, let asked):
                    acted = true
                    // A voice in the room can't teach Flick anything unless the user agrees.
                    if overheard { guard asked, await onAsk("Remember “\(f)”?", true) != nil else { continue } }
                    do { var m = Memory(); try m.add(f, asked: asked); try m.save(); saved = true; log("  \(raw)") }
                    catch let m as Miss {
                        log("  \(raw)  FAILED: \(m.why)")
                        note = "`\(raw)` failed: \(m.why). Nothing after it was run."; halted = true
                    }
                case .forget(let which):
                    acted = true
                    var m = Memory(), gone: [Memory.Fact] = []
                    if which == "all" { gone = m.facts }
                    else if let n = Int(which.filter(\.isNumber)), memory.facts.indices.contains(n - 1) { gone = [memory.facts[n - 1]] }
                    if gone.count > 1 || overheard, !gone.isEmpty, await onAsk(gone.count > 1 ? "Forget all \(gone.count) things?" : "Forget “\(gone[0].text)”?", true) == nil { return "Kept everything." }
                    gone.forEach { m.remove($0) }
                    // Forgetting everything includes this conversation.
                    if which == "all" { past = Past() }
                    do { if !gone.isEmpty { try m.save() }; log("  \(raw)") } catch { note = "`\(raw)` failed: the memory file could not be written"; halted = true }
                case .ask(let q):
                    guard let a = await onAsk(q, false) else { return "Stopped." }
                    note = "the user answered: \(a)"
                    past.add(current, "(you asked: \(q) The user said: \(a))")
                    acted = true; halted = true
                    snap = await fresh(snap)
                case .strong:
                    acted = true; halted = true
                    if speed == .auto, s.speed == .fast { rise = true } else { note = "You are the strongest model there is. Carry on." }
                case .see: acted = true; halted = true
                    snap = await fresh(snap)
                case .look(let screen): acted = true; halted = true; look = !screen; all = screen
                    snap = await fresh(snap)
                default:
                    acted = true
                    if case .open = act { opened = true }
                    doing = describe(act, snap)
                    onStep(doing)
                    do {
                        // Named by its words: it may only just have appeared, so look again. Ids in this reply keep meaning the old window.
                        var act = act, here = snap
                        let named: Bool
                        if case .click(.named(let words), let press) = act {
                            let (now, id) = try await find(words, snap)
                            here = now; act = .click(.id(id), press); named = true
                        } else { named = false }
                        // Nobody said Flick's name, so this always asks, even with the setting off.
                        if guarded || overheard, let what = risky(act, here), await onAsk("\(what)?", true) == nil {
                            if extra.isEmpty { return "Stopped before “\(what)”." }
                            // "No, change it to Friday first" is a no with new orders.
                            note = "the user said no to `\(raw)` and added: \(extra.joined(separator: " "))\nNothing after your last step was run."
                            extra = []; halted = true
                            snap = await fresh(snap)
                            continue
                        }
                        // The user is saying something. Their words come before the next step.
                        while Date() < hush, extra.isEmpty { try await Task.sleep(for: .milliseconds(40)); try check() }
                        if !extra.isEmpty { note = added(); halted = true; log("  steered"); snap = await fresh(snap); continue }
                        await leaving(); try check()
                        // From here on the page may change because of Flick itself. Waiting changes nothing.
                        switch act { case .wait, .until: break; default: seen = nil; acting = Date() }
                        if named { try await perform(act, &here, view, whole) } else { try await perform(act, &snap, view, whole) }
                        log("  \(raw)  (\(ms(t)))")
                        if seen == nil { acting = Date() }
                        trail.append(raw); misses = 0
                    } catch let m as Miss {
                        misses += 1
                        log("  \(raw)  FAILED: \(m.why)")
                        note = "`\(raw)` failed: \(m.why). Nothing after it was run."
                        halted = true
                        snap = await fresh(snap)
                    }
                }
            }
            try check()
            if acted {
                idle = 0
                if !halted { snap = await fresh(snap) }
            } else {
                idle += 1
                if idle > 1 { throw Miss("Claude didn't give a usable step") }
                note = "Reply with actions only."
            }
            let now = did.joined(separator: "\n")
            same = !now.isEmpty && now == last ? same + 1 : 0
            last = now
            // Looking and waiting may take a while. Clicking the same thing over and over is being stuck.
            let calm = did.allSatisfy { l in ["see", "look", "wait", "until"].contains { l.lowercased().hasPrefix($0) } }
            // The fast model is stuck. The strong one gets a try before giving up.
            if speed == .auto, s.speed == .fast, misses >= 3 || (!calm && same >= 3) { rise = true }
            if same >= (calm ? 20 : 6) { throw Miss("I kept doing the same step without getting anywhere, so I stopped") }
            if !opened, let snap, Hands.userLast() > max(acting, began), let old = shown, old.gone(snap) {
                log("  the user left the page"); left = true
                try check()
            }
            if !opened, !site.isEmpty, case let there = Agent.host(snap), !there.isEmpty, there != site {
                note += (note.isEmpty ? "" : "\n") + "the page went from \(site) to \(there), and you didn't `open` it. If that was an ad or a mistake, get back to \(site) and carry on: key cmd+[ if it is the same tab, or close only the new one."
            }
            text = ""
            if rise {
                rise = false; misses = 0; same = 0
                guard let big = strong?.alive == true ? strong : Claude.open(.careful) else { continue }
                log("  strong model takes over")
                onStep("Thinking harder")
                s.close(); s = big; live = big; strong = nil; sent = 0
                text = head + "\n\na faster model started on this" + (trail.isEmpty ? "." : ". Its last steps: " + trail.suffix(15).joined(separator: "; ")) + (told.isEmpty ? "" : "\nThe user also said during the task: " + told.joined(separator: ". ")) + "\nCarry on from the window below."
                continue
            }
            if sent > Agent.room, acted, let (new, notes) = try await handOver(s) {
                s = new; live = new; sent = 0
                text = head + "\n\nyou are \(turn) steps into this goal already. Your own notes from before: \(notes)\(told.isEmpty ? "" : "\nThe user also said during the task, and it still counts: " + told.joined(separator: ". "))\nCarry on from the window below. Don't start again."
            }
            if snap != nil, turn > 1 || acted { onStep("Thinking") }
        }
        throw Miss("That took too many steps, so I stopped")
    }

    static let most = 1000
    /// Letters sent before a long task moves to a new conversation, well before Claude's memory for one is full.
    static let room = ProcessInfo.processInfo.environment["FLICK_ROOM"].flatMap(Int.init) ?? 400_000

    /// Claude writes down where it is, and a new conversation takes over from that.
    private func handOver(_ s: Talk) async throws -> (Talk, String)? {
        var left = ""
        for try await raw in s.send("This conversation is getting long, so a new one takes over now. Reply with one line only, starting with `done`: everything it needs to carry on. What is finished, what is left, how it works, and anything you found that the goal needs.") {
            if case .done(let a)? = Act(raw) { left = a } else if !left.isEmpty { left += " " + raw }
        }
        try Task.checkCancellation()
        guard !left.isEmpty, let new = Claude.open(s.speed) else { return nil }
        log("  handed over: \(left)")
        s.close()
        return (new, left)
    }
    private static func host(_ s: Snapshot?) -> String { host(s?.url ?? "") }
    nonisolated static func host(_ url: String) -> String { URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? "" }

    /// The control with these words on it, waiting up to 10 seconds for it to show.
    private func find(_ words: String, _ s: Snapshot?) async throws -> (Snapshot, Int) {
        guard let s else { throw Miss("no app is in front") }
        let start = Date(), roles: Set<String> = ["button", "link", "menuitem", "menubutton", "tab", "checkbox", "radio", "switch", "popup", "toggle", "field", "row", "cell"]
        while Date().timeIntervalSince(start) < 10 {
            try check()
            if !extra.isEmpty { throw Miss("the user said something first") }
            if let now = await Task.detached(priority: .userInitiated, operation: { Hands.target(s.app).map { Screen.read($0) } }).value {
                let can = now.items.enumerated().filter { roles.contains($0.element.role) && !$0.element.marks.contains("(off)") }
                if let hit = can.first(where: { $0.element.label.caseInsensitiveCompare(words) == .orderedSame })
                    ?? can.first(where: { $0.element.label.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) { return (now, hit.offset + 1) }
            }
            await leaving()
            try await Task.sleep(for: .milliseconds(80))
        }
        throw Miss("nothing to click with “\(words)” on it in 10 seconds")
    }

    private func fresh(_ old: Snapshot?) async -> Snapshot? {
        await Task.detached(priority: .userInitiated) { await Screen.settled(after: old) }.value
    }

    private func perform(_ act: Act, _ snap: inout Snapshot?, _ view: (CGPoint) -> CGPoint, _ whole: Bool) async throws {
        if case .open(let what) = act {
            let app = try await Task.detached(priority: .userInitiated) { try await Apps.open(what) }.value
            // Keep a target for keys and menus. Old ids stay invalid on purpose.
            if let app { snap = Snapshot(app: app, window: nil, frame: .zero, items: [], text: "", busy: false, ms: 0) }
            return
        }
        guard let s = snap else { throw Miss("no app is in front") }
        func item(_ id: Int) throws -> Item {
            guard let i = s[id] else { throw Miss("there is no \(id) in the latest window") }
            return i
        }
        let work: @Sendable () async throws -> Void
        switch act {
        case .click(.id(let id), let press):
            let i = try item(id); work = { try Hands.click(i, press, in: s) }
        case .click(.named, _): return
        case .click(.point(let p), let press):
            let q = view(p)
            guard s.frame.contains(q) else { throw Miss(whole ? "only the window in front can be clicked. `open` the other app first" : "that point is outside the window") }
            work = { Pointer.show(q); try Hands.mouse(q, press, pid: s.pid) }
        case .set(let id, let t):
            let i = try item(id); work = { try Hands.set(i, t, in: s) }
        case .type(let t): work = { try secureCheck(s.pid); try Hands.type(t, pid: s.pid) }
        case .key(let k): work = { try Hands.key(k, pid: s.pid) }
        case .menu(let m): work = { try Hands.menu(m, pid: s.pid) }
        case .scroll(let d, let id):
            let f = try id.map { try item($0).frame } ?? s.frame
            // Without an id, the middle may be a part that doesn't scroll. Then try lower and higher.
            let spots = (id == nil ? [0.5, 0.75, 0.3] : [0.5]).map { CGPoint(x: f.midX, y: f.minY + f.height * $0) }
            work = { try Hands.scroll(d, at: spots, by: s.frame.height, in: s) }
        case .drag(let from, let goal):
            func spot(_ x: Act.Spot) throws -> CGPoint {
                switch x {
                case .id(let id):
                    guard let f = try item(id).el.frame, f.width > 0 else { throw Miss("that control is gone") }
                    return CGPoint(x: f.midX, y: f.midY)
                case .point(let p): return view(p)
                case .named: throw Miss("dragging needs an id or a point")
                }
            }
            let a = try spot(from), b: CGPoint
            switch goal { case .spot(let x): b = try spot(x); case .by(let d): b = CGPoint(x: a.x + d.width, y: a.y + d.height) }
            guard s.frame.contains(a), s.frame.contains(b) else { throw Miss("dragging has to start and end inside the window") }
            work = { try Hands.drag(a, b, pid: s.pid) }
        case .until(let t): return try await wait(10, for: t, s.app)
        case .wait(let n, let t): return try await wait(n, for: t, s.app)
        default: return
        }
        let t = Task.detached(priority: .userInitiated, operation: work)
        try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
    }

    private func wait(_ secs: Double, for t: String, _ app: NSRunningApplication) async throws {
        let start = Date()
        while Date().timeIntervalSince(start) < secs {
            try check()
            // Something was said. It comes first.
            if !extra.isEmpty { return }
            let now = t.isEmpty && (seen != nil || Date().timeIntervalSince(start) < 0.3) ? nil : await Task.detached(priority: .userInitiated) { Hands.target(app).map { Screen.read($0) } }.value
            if !t.isEmpty, now?.contains(t) == true { return }
            // The page has settled after the last step, so from now on a change is not Flick's doing.
            if seen == nil, let now, now.at.timeIntervalSince(start) > 0.3 { seen = now }
            await leaving()
            try await Task.sleep(for: .milliseconds(secs > 20 ? 500 : 80))
        }
        if !t.isEmpty { throw Miss("“\(t)” did not appear in \(Int(secs)) seconds") }
    }

    // MARK: Words

    /// Buttons that can't be undone get a yes or no first.
    private func risky(_ act: Act, _ s: Snapshot?) -> String? {
        var name = ""
        switch act {
        case .click(.id(let id), .single):
            guard let i = s?[id], ["button", "menuitem", "link", "menubutton"].contains(i.role) else { return nil }
            name = i.label
        case .menu(let m): name = m.split(separator: ">").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        case .key(let k):
            let n = k.lowercased().replacingOccurrences(of: " ", with: "")
            if ["cmd+delete", "cmd+backspace", "cmd+shift+delete", "cmd+shift+backspace"].contains(n), s?.app.bundleIdentifier == "com.apple.finder" { return "Move to Trash" }
            if n == "cmd+shift+d", s?.app.bundleIdentifier == "com.apple.mail" { return "Send this email" }
            return nil
        default: return nil
        }
        let words = name.split(separator: " ")
        guard words.count <= 5, name.range(of: #"^(send|delete|remove|erase|discard|empty|move to (trash|bin)|buy|purchase|pay|place order|order now|check ?out|submit|post|publish|tweet|transfer|withdraw|confirm|unsubscribe|sign out|log ?out|shut down|restart)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return name
    }

    private func describe(_ a: Act, _ s: Snapshot?) -> String {
        func name(_ id: Int) -> String { let l = s?[id]?.label ?? ""; return l.isEmpty ? s?[id]?.role ?? "it" : String(l.prefix(40)) }
        switch a {
        case .open(let w):
            if let h = URL(string: w.contains("://") ? w : "https://" + w)?.host, w.contains(".") { return "Opening \(h.replacingOccurrences(of: "www.", with: ""))" }
            return "Opening \(w)"
        case .click(.id(let i), _): return "Clicking \(name(i))"
        case .click(.named(let w), _): return "Clicking \(w.prefix(40))"
        case .wait(let n, let t): return t.isEmpty ? "Waiting \(Int(n)) seconds" : "Waiting for \(t.prefix(40))"
        case .click: return "Clicking"
        case .set(_, let t), .type(let t): return "Typing \(t.prefix(40))"
        case .key(let k): return "Pressing \(k)"
        case .menu(let m): return m.replacingOccurrences(of: ">", with: "›")
        case .scroll(let d, _): return "Scrolling \(d)"
        case .drag(.id(let i), _): return "Dragging \(name(i))"
        case .drag: return "Dragging"
        case .until: return "Waiting for the page"
        default: return "Looking"
        }
    }

    private func ms(_ d: Date) -> String { "\(Int(Date().timeIntervalSince(d) * 1000)) ms" }
}

private func secureCheck(_ pid: pid_t) throws {
    if AXUIElementCreateApplication(pid).element("AXFocusedUIElement")?.string("AXSubrole") == "AXSecureTextField" {
        throw Miss("password fields are for the user to fill in")
    }
}
