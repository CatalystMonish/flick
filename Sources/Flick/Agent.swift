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
    private var peek: Task<Snapshot?, Never>?
    private var past = Past()
    private var current = 0, doing = ""
    /// True if this task put something in the long-term memory.
    private(set) var saved = false

    /// Said while a task is running: "no, the other one". Claude hears it at the next step.
    private var extra: [String] = []
    /// `sure` is false for something overheard. Claude may use it, but it isn't kept in the conversation.
    func steer(_ t: String, sure: Bool = true) {
        extra.append(sure ? t : "(overheard, may not be meant for you) " + t)
        if sure { past.add(current, "Then: " + t) }
    }

    /// Keeps Claude ready between tasks while always listening.
    func standby() { if ready?.alive != true || ready?.speed != speed { ready?.close(); ready = Claude.open(speed) } }

    /// Runs on the key press: by the time the user has finished speaking, Claude and the window are both ready.
    func prepare() {
        Hands.learnLayout()
        if ready?.alive != true || ready?.speed != speed { ready?.close(); ready = Claude.open(speed) }
        peek = Task.detached(priority: .userInitiated) {
            guard let app = Screen.front() else { return nil }
            Screen.wake(app)
            return Screen.read(app)
        }
    }

    func cancelPrepare() { ready?.close(); ready = nil; peek = nil }

    /// Returns nil if Claude decides an overheard sentence was not meant for it.
    func run(_ goal: String, overheard: Bool = false) async throws -> String? {
        let earlier = past.text(), id = past.begin(goal)
        current = id; doing = ""; saved = false
        do {
            let r = try await go(goal, overheard, earlier)
            if let r { past.end(id, r) } else { past.drop(id) }
            return r
        } catch {
            let at = doing.isEmpty ? "" : " Last step: \(doing)."
            if overheard, doing.isEmpty { past.drop(id) }
            else if Task.isCancelled || error is CancellationError { past.end(id, "(the user stopped this before it was finished.\(at))") }
            else { past.end(id, "(this failed: \((error as? Miss)?.why ?? error.localizedDescription).\(at))") }
            throw error
        }
    }

    private func go(_ goal: String, _ overheard: Bool, _ earlier: String) async throws -> String? {
        let t0 = Date()
        extra = []
        Hands.begin()
        Hands.onWait = { Task { @MainActor [weak self] in self?.onStep("Waiting for you to pause"); self?.log("  waiting for the user to pause") } }
        let memory = Memory()
        // "Always use Crest instead of Safari" has to be read by Claude, so an app with a rule about it isn't opened blindly.
        if !overheard, let app = Apps.instant(goal), !memory.warns(about: app) {
            onStep("Opening \(app.capitalized)")
            _ = try await Task.detached { try await Apps.open(app) }.value
            cancelPrepare()
            log("instant \(ms(t0))")
            return "Opened \(app.capitalized)."
        }
        if ready == nil || peek == nil { prepare() }
        guard let s = ready else { throw Miss("Claude Code isn't installed") }
        ready = nil
        defer { s.close() }

        var snap = await peek?.value
        peek = nil
        var text = memory.text + earlier + Ink.shared.text + (overheard ? "overheard in the room, maybe not meant for you: \(goal)\n" : "goal: \(goal)\n")
        text += "now: \(Date().formatted(date: .complete, time: .shortened))\nrunning: "
        text += NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).joined(separator: ", ")
        var note = "", look = false, all = false, idle = 0, writing = false
        onStep("Thinking")

        for turn in 1...40 {
            try Task.checkCancellation()
            var jpeg: Data?
            // How a point on the picture becomes a point on the screen.
            var origin = snap?.frame.origin ?? .zero, scale: CGFloat = 1, whole = false
            if all, let p = await Screen.everything(near: snap?.frame) {
                jpeg = p.jpeg; scale = p.scale; origin = p.origin; whole = true
                text += "\n\n(the picture shows the whole screen)" + (snap.map { "\n\n" + $0.text } ?? "")
            } else if let sn = snap {
                // Nearly no text means a canvas app or a game. Send the picture right away instead of losing a turn.
                if look || sn.items.count < 4, let p = await Screen.picture(sn) { jpeg = p.jpeg; scale = p.scale }
                else if look { note += "\n(no picture: Screen Recording is off for Flick)" }
                text += "\n\n" + sn.text
            } else { text += "\n\n(no app in front)" }
            if !note.isEmpty { text = note + "\n" + text }
            note = ""; look = false; all = false
            let view = { (p: CGPoint) in CGPoint(x: origin.x + p.x / scale, y: origin.y + p.y / scale) }

            let sent = Date()
            var first = true, acted = false, halted = false
            log("turn \(turn): \(snap?.items.count ?? 0) items read in \(snap?.ms ?? 0) ms")
            for try await raw in s.send(text, jpeg: jpeg) {
                try Task.checkCancellation()
                // The next lines of a note, which should have been one line. Actions are always written in lower case.
                if writing, !halted, let c = raw.trimmingCharacters(in: .whitespaces).first, !c.isLowercase { Ink.shared.more(raw); continue }
                guard let act = Act(raw) else { if !raw.isEmpty { log("  ? \(raw)") }; continue }
                if first { first = false; log("  first action after \(ms(sent))") }
                if halted { continue }
                if !extra.isEmpty {
                    note = "the user just added: \(extra.joined(separator: " "))\nThis comes first. Nothing after your last step was run."
                    extra = []; acted = true; halted = true
                    log("  steered")
                    snap = await fresh(snap)
                    continue
                }
                let t = Date()
                writing = false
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
                case .see: acted = true; halted = true
                    snap = await fresh(snap)
                case .look(let screen): acted = true; halted = true; look = !screen; all = screen
                    snap = await fresh(snap)
                default:
                    acted = true
                    doing = describe(act, snap)
                    onStep(doing)
                    do {
                        // Nobody said Flick's name, so this always asks, even with the setting off.
                        if guarded || overheard, let what = risky(act, snap), await onAsk("\(what)?", true) == nil {
                            if extra.isEmpty { return "Stopped before “\(what)”." }
                            // "No, change it to Friday first" is a no with new orders.
                            note = "the user said no to `\(raw)` and added: \(extra.joined(separator: " "))\nNothing after your last step was run."
                            extra = []; halted = true
                            snap = await fresh(snap)
                            continue
                        }
                        try await perform(act, &snap, view, whole)
                        log("  \(raw)  (\(ms(t)))")
                    } catch let m as Miss {
                        log("  \(raw)  FAILED: \(m.why)")
                        note = "`\(raw)` failed: \(m.why). Nothing after it was run."
                        halted = true
                        snap = await fresh(snap)
                    }
                }
            }
            if acted {
                idle = 0
                if !halted { snap = await fresh(snap) }
            } else {
                idle += 1
                if idle > 1 { throw Miss("Claude didn't give a usable step") }
                note = "Reply with actions only."
            }
            text = ""
            if snap != nil, turn > 1 || acted { onStep("Thinking") }
        }
        throw Miss("That took too many steps, so I stopped")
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
                }
            }
            let a = try spot(from), b: CGPoint
            switch goal { case .spot(let x): b = try spot(x); case .by(let d): b = CGPoint(x: a.x + d.width, y: a.y + d.height) }
            guard s.frame.contains(a), s.frame.contains(b) else { throw Miss("dragging has to start and end inside the window") }
            work = { try Hands.drag(a, b, pid: s.pid) }
        case .until(let t):
            work = {
                let start = Date()
                while Date().timeIntervalSince(start) < 10 {
                    try Task.checkCancellation()
                    if let f = Hands.target(s.app), Screen.read(f).contains(t) { return }
                    try await Task.sleep(for: .milliseconds(80))
                }
                throw Miss("“\(t)” did not appear in 10 seconds")
            }
        default: return
        }
        let t = Task.detached(priority: .userInitiated, operation: work)
        try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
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
