import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// One line from Claude, for example `click 12` or `type hello`.
enum Act {
    enum Spot { case id(Int), point(CGPoint), named(String) }
    enum Press { case single, double, right }
    case open(String), click(Spot, Press), type(String), set(Int, String), key(String), menu(String)
    case scroll(String, Int?), until(String), wait(Double, String), look(all: Bool), see, strong, ask(String), done(String), ignore
    enum Goal { case spot(Spot), by(CGSize) }
    case drag(Spot, Goal)
    /// Something to point out: one or more controls, some words inside one, or an area on a picture.
    enum Place { case ids(ClosedRange<Int>, words: String?), area(CGRect) }
    case mark(Ink.Kind, Place, String), write(Ink.Side, String), clear
    case remember(String, asked: Bool), forget(String)

    init?(_ line: String) {
        let s = line.trimmingCharacters(in: .whitespaces)
        let cut = s.firstIndex(of: " ") ?? s.endIndex
        let verb = s[..<cut].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":`"))
        let rest = cut == s.endIndex ? "" : String(s[s.index(after: cut)...])
        let arg = rest.trimmingCharacters(in: .whitespaces)
        switch verb {
        case "open" where !arg.isEmpty: self = .open(arg)
        case "click", "double", "right":
            // `click "Next"` finds the control by its words, so a button that isn't there yet can still be named.
            let words = arg.firstMatch(of: #/^["“](.+)["”]$/#).map { String($0.1) }
            guard let spot = words.map({ Spot.named($0) }) ?? Act.spot(arg) else { return nil }
            self = .click(spot, verb == "double" ? .double : verb == "right" ? .right : .single)
        case "type" where !rest.isEmpty: self = .type(rest.replacingOccurrences(of: "\\n", with: "\n"))
        case "set":
            let p = arg.split(separator: " ", maxSplits: 1)
            guard let f = p.first, let id = Int(f) else { return nil }
            self = .set(id, p.count > 1 ? String(p[1]).replacingOccurrences(of: "\\n", with: "\n") : "")
        case "key" where !arg.isEmpty: self = .key(arg)
        case "menu" where !arg.isEmpty: self = .menu(arg)
        case "scroll":
            let p = arg.split(separator: " ")
            self = .scroll(p.first.map { $0.lowercased() } ?? "down", p.count > 1 ? Int(p[1]) : nil)
        case "until" where !arg.isEmpty: self = .until(arg.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        case "wait":
            // `wait 30`, or `wait 120 Download complete` to go on as soon as that shows.
            let p = arg.split(separator: " ", maxSplits: 1)
            guard let n = p.first.flatMap({ Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) }), n > 0 else { return nil }
            self = .wait(min(n, 900), p.count > 1 ? p[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) : "")
        case "look": self = .look(all: arg.lowercased().hasPrefix("screen"))
        case "drag":
            guard let m = arg.firstMatch(of: #/^(\d+(?:\s*,\s*\d+)?)(?:\s+|(?=[->]))(to|by|->|>)?\s*(-?\d+(?:\s*,\s*-?\d+)?)$/#.ignoresCase()), let from = Act.spot(String(m.1)) else { return nil }
            if m.2?.lowercased() == "by" {
                let n = m.3.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard n.count == 2 else { return nil }
                self = .drag(from, .by(CGSize(width: n[0], height: n[1])))
            } else {
                guard let to = Act.spot(String(m.3)) else { return nil }
                self = .drag(from, .spot(to))
            }
        case "box", "highlight", "label":
            guard let kind = Ink.Kind(rawValue: verb), let (place, words) = Act.place(arg, kind) else { return nil }
            self = .mark(kind, place, words.replacingOccurrences(of: "\\n", with: "\n"))
        case "write" where !arg.isEmpty:
            let (side, words) = Ink.Side.cut(arg)
            guard !words.isEmpty else { return nil }
            self = .write(side, words.replacingOccurrences(of: "\\n", with: "\n"))
        case "clear": self = .clear
        case "see": self = .see
        case "strong": self = .strong
        case "ask" where !arg.isEmpty: self = .ask(arg)
        case "done": self = .done(arg)
        case "ignore": self = .ignore
        case "remember", "note": if arg.isEmpty { return nil }; self = .remember(arg, asked: verb == "remember")
        case "forget" where !arg.isEmpty: self = .forget(arg.lowercased())
        default: return nil
        }
    }

    /// `12`, `3-7`, `12 "these words"` or `x,y,width,height`, and what is left of the line.
    private static func place(_ s: String, _ kind: Ink.Kind) -> (Place, String)? {
        func quoted(_ t: String) -> (String, String)? {
            t.firstMatch(of: #/^["“]([^"”]+)["”]\s*(.*)$/#).map { (String($0.1), String($0.2)) }
        }
        if let m = s.firstMatch(of: #/^(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)(?:\s*,\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?))?\s*(.*)$/#), let x = Double(m.1), let y = Double(m.2) {
            let w = m.3.flatMap { Double($0) } ?? 0, h = m.4.flatMap { Double($0) } ?? 0, rest = String(m.5)
            let area = w > 0 && h > 0 ? CGRect(x: x, y: y, width: w, height: h) : CGRect(x: x - 14, y: y - 14, width: 28, height: 28)
            return (.area(area), quoted(rest).flatMap { $0.1.isEmpty ? $0.0 : nil } ?? rest)
        }
        guard let m = s.firstMatch(of: #/^(\d+)(?:\s*-\s*(\d+))?\b\s*(.*)$/#), let a = Int(m.1) else { return nil }
        let b = m.2.flatMap { Int($0) } ?? a, rest = String(m.3)
        guard let (words, more) = quoted(rest) else { return (.ids(min(a, b)...max(a, b), words: nil), rest) }
        // A label needs words of its own, so quotes with nothing after them are those words.
        return more.isEmpty && kind == .label ? (.ids(min(a, b)...max(a, b), words: nil), words) : (.ids(min(a, b)...max(a, b), words: words), more)
    }

    private static func spot(_ s: String) -> Spot? {
        let n = s.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }
        if s.contains(","), n.count >= 2 { return .point(CGPoint(x: n[0], y: n[1])) }
        return n.first.map { .id(Int($0)) }
    }
}

struct Miss: Error { let why: String; init(_ w: String) { why = w } }

enum Hands {
    private static let source = CGEventSource(stateID: .privateState)

    // MARK: Sharing the Mac with the user

    static var onWait: @Sendable () -> Void = {}
    private static var began = Date.distantPast, lastMouse = Date.distantPast
    static func begin() { began = Date() }
    /// The tests float their own window and must not take the front from the user.
    static var testing = Screen.test != nil

    /// True if the person at the Mac typed or clicked in the last `s` seconds, not counting our own clicks.
    static func userActive(_ s: Double) -> Bool {
        let now = Date(), last = userLast()
        return last > began.addingTimeInterval(0.2) && now.timeIntervalSince(last) < s
    }
    /// When the person last typed or clicked. The tests say so themselves.
    static func userLast() -> Date {
        if let touched { return touched }
        let now = Date()
        let typed = now.addingTimeInterval(-CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown))
        let clicked = now.addingTimeInterval(-CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown))
        let mine = abs(clicked.timeIntervalSince(lastMouse)) < 0.15
        return mine ? typed : max(typed, clicked)
    }
    static var touched: Date?

    /// Which app to work on: the one we were in, unless our own action brought another one forward.
    static func target(_ old: NSRunningApplication?) -> NSRunningApplication? {
        guard let old, !old.isTerminated else { return Screen.front() }
        guard let f = Screen.front(), f.processIdentifier != old.processIdentifier else { return old }
        return userActive(3) ? old : f
    }

    /// Brings the app back if the user went elsewhere, but waits until they stop typing first.
    static func forward(_ pid: pid_t) throws {
        if testing { return }
        func there() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        if there() { return }
        let start = Date()
        if userActive(1.2) { onWait() }
        while userActive(1.2) {
            if Date().timeIntervalSince(start) > 30 { throw Miss("the user is busy in another app") }
            usleep(50000)
        }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue)
        let asked = Date()
        while !there() {
            if Date().timeIntervalSince(asked) > 1.5 { throw Miss("the app would not come to the front") }
            usleep(10000)
        }
        usleep(40000)
    }

    // MARK: Click

    static func click(_ it: Item, _ press: Act.Press, in s: Snapshot) throws {
        guard let spot = it.el.frame, spot.width > 0 else { throw Miss("that control is gone") }
        Pointer.show(CGPoint(x: spot.midX, y: spot.midY))
        if press == .single {
            if it.role == "field" {
                AXUIElementSetAttributeValue(it.el, "AXFocused" as CFString, kCFBooleanTrue)
                if it.el.any("AXFocused") as? Bool == true { return }
            } else if ["button", "checkbox", "radio", "switch", "tab", "menuitem", "popup", "menubutton", "toggle", "link"].contains(it.role) {
                AXUIElementSetMessagingTimeout(it.el, 0.4)
                let e = AXUIElementPerformAction(it.el, kAXPressAction as CFString)
                // A menu that opens keeps the call waiting. That is a success.
                if e == .success || e == .cannotComplete { return }
                if e == .invalidUIElement { throw Miss("that control is gone") }
            }
        } else if press == .right, AXUIElementPerformAction(it.el, "AXShowMenu" as CFString) == .success { return }
        try mouse(CGPoint(x: spot.midX, y: spot.midY), press, pid: s.pid)
    }

    static func mouse(_ p: CGPoint, _ press: Act.Press, pid: pid_t) throws {
        try forward(pid)
        Ink.through(true); defer { Ink.through(false) }
        try mine(p, pid)
        let back = CGEvent(source: nil)?.location
        lastMouse = Date()
        let right = press == .right
        let button: CGMouseButton = right ? .right : .left
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
        usleep(8000)
        for n in 1...(press == .double ? 2 : 1) {
            for down in [true, false] {
                let t: CGEventType = right ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .leftMouseDown : .leftMouseUp)
                let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: button)
                e?.flags = []
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                e?.post(tap: .cghidEventTap)
                usleep(12000)
            }
        }
        if let back { usleep(10000); CGWarpMouseCursorPosition(back) }
    }

    /// Never act through onto another app's window.
    private static func mine(_ p: CGPoint, _ pid: pid_t) throws {
        var hit: AXUIElement?
        var owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let hit else { return }
        AXUIElementGetPid(hit, &owner)
        if owner != pid, NSRunningApplication(processIdentifier: owner)?.activationPolicy == .regular { throw Miss("another window covers that spot") }
    }

    // MARK: Drag

    static func drag(_ a: CGPoint, _ b: CGPoint, pid: pid_t) throws {
        Pointer.show(a, press: false)
        try forward(pid)
        Ink.through(true); defer { Ink.through(false) }
        try mine(a, pid); try mine(b, pid)
        let back = CGEvent(source: nil)?.location
        func post(_ t: CGEventType, _ p: CGPoint) {
            let e = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
            e?.flags = []
            e?.setIntegerValueField(.mouseEventClickState, value: 1)
            e?.post(tap: .cghidEventTap)
        }
        lastMouse = Date()
        post(.mouseMoved, a); usleep(15000)
        post(.leftMouseDown, a)
        // Whatever happens from here on, the button must come up again.
        defer { post(.leftMouseUp, b); usleep(20000); if let back { CGWarpMouseCursorPosition(back) } }
        usleep(60000)
        DispatchQueue.main.async { MainActor.assumeIsolated { Pointer.shared.press(); _ = Pointer.shared.glide(to: b) } }
        let steps = min(40, max(14, Int(hypot(b.x - a.x, b.y - a.y) / 14)))
        for i in 1...steps {
            let k = CGFloat(i) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k))
            usleep(8000)
        }
        // The place it lands on needs a moment to notice.
        usleep(90000)
    }

    /// Sliders take a number. Setting it is exact, dragging is not.
    static func slide(_ it: Item, _ text: String) throws {
        guard let want = Double(text.filter { $0.isNumber || $0 == "." || $0 == "-" }) else { throw Miss("a slider needs a number") }
        func now() -> Double? { (it.el.any("AXValue") as? NSNumber)?.doubleValue }
        let low = (it.el.any("AXMinValue") as? NSNumber)?.doubleValue, high = (it.el.any("AXMaxValue") as? NSNumber)?.doubleValue
        if let low, let high, want < low || want > high { throw Miss("this slider goes from \(low) to \(high)") }
        if let f = it.el.frame { Pointer.show(CGPoint(x: f.midX, y: f.midY)) }
        let near = max(0.001, ((high ?? 1) - (low ?? 0)) * 0.02)
        func spoken() -> String { it.el.any("AXValueDescription") as? String ?? "" }
        func step(up: Bool) { AXUIElementPerformAction(it.el, (up ? kAXIncrementAction : kAXDecrementAction) as CFString) }
        let was = now(), said = spoken()
        AXUIElementSetAttributeValue(it.el, "AXValue" as CFString, NSNumber(value: want))
        usleep(30000)
        // iPad apps on the Mac repeat the number back without moving. What they would say aloud gives them away, and one real step makes them honest again.
        var fooled = false
        if let was, abs(was - want) > near, said.contains(where: \.isNumber) {
            let start = Date()
            while spoken() == said, Date().timeIntervalSince(start) < 0.15 { usleep(15000) }
            fooled = spoken() == said
            if fooled { step(up: was < want); usleep(60000) }
        }
        // Some apps only take one step at a time.
        for _ in 0..<60 {
            guard let n = now(), abs(n - want) > near else { break }
            step(up: n < want)
            usleep(fooled ? 60000 : 12000)
            guard let m = now(), m != n else { break }
            if (m < want) != (n < want) { if abs(m - want) > abs(n - want) { step(up: m < want); usleep(60000) }; break }
        }
        guard let n = now() else { throw Miss("can't tell where this slider stands, look at it") }
        if abs(n - want) > near { throw Miss("the slider is at \(String(format: "%g", n)) now and won't go to \(String(format: "%g", want)) in steps, `drag` it the rest of the way") }
    }

    // MARK: Scroll

    /// Scrolls and checks that something moved. Some apps only take wheel clicks, and some only listen to their scroll bar.
    static func scroll(_ dir: String, at spots: [CGPoint], by h: CGFloat, in s: Snapshot) throws {
        guard let first = spots.first else { return }
        Pointer.show(first, press: false)
        try forward(s.pid)
        Ink.through(true); defer { Ink.through(false) }
        let back = CGEvent(source: nil)?.location
        defer { if let back { CGWarpMouseCursorPosition(back) } }
        // Only where this app is on top. A window lying over it would scroll instead.
        let free = spots.filter { (try? mine($0, s.pid)) != nil }
        if free.isEmpty { try mine(first, s.pid) }
        for (n, p) in free.enumerated() {
            let probes = s.items.filter { $0.frame.width > 1 }
                .sorted { hypot($0.frame.midX - p.x, $0.frame.midY - p.y) < hypot($1.frame.midX - p.x, $1.frame.midY - p.y) }
                .prefix(8).compactMap { i in i.el.frame.map { (i.el, $0.origin) } }
            func moved() -> Bool {
                let start = Date()
                while Date().timeIntervalSince(start) < 0.2 {
                    if probes.contains(where: { el, was in el.frame.map { abs($0.minX - was.x) + abs($0.minY - was.y) > 1 } ?? true }) { return true }
                    usleep(12000)
                }
                return false
            }
            CGWarpMouseCursorPosition(p)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(12000)
            let far = dir == "top" || dir == "bottom"
            /// To the very end: keep going until it stops moving, and not past it.
            func run(_ clicks: Bool) -> Bool {
                wheel(dir, p, h, clicks: clicks)
                guard !probes.isEmpty, moved() else { return false }
                guard far, let el = probes.first?.0 else { return true }
                var last = el.frame, same = 0
                for _ in 0..<80 where same < 4 {
                    wheel(dir, p, h, clicks: clicks); usleep(18000)
                    let now = el.frame
                    same = now == last ? same + 1 : 0; last = now
                }
                return true
            }
            if run(n > 0) { return }
            // Nothing to measure by, as in a game or a drawing. Leave time and trust it.
            if probes.isEmpty { usleep(70000); return }
            if n == 0, run(true) { return }
            if bar(dir, p), moved() { return }
        }
        throw Miss("nothing moved. It may be at the end already. Otherwise give the id of something inside the part that scrolls, or `drag` its scroll bar")
    }

    private static func wheel(_ dir: String, _ p: CGPoint, _ h: CGFloat, clicks: Bool) {
        let amount = clicks ? 5 : Int32(max(120, h * 0.8))
        let y = dir == "down" || dir == "bottom" ? -amount : dir == "up" || dir == "top" ? amount : 0
        let x = dir == "right" ? -amount : dir == "left" ? amount : 0
        for _ in 0..<(clicks ? max(3, Int(h * 0.8 / 85)) : 1) {
            let e = CGEvent(scrollWheelEvent2Source: source, units: clicks ? .line : .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)
            e?.location = p
            // Marks it as trackpad scrolling. Apps like Mos hold back mouse wheels and replay them slowly, long after the pointer has left.
            e?.setIntegerValueField(.scrollWheelEventScrollCount, value: 1)
            e?.post(tap: .cghidEventTap)
            usleep(4000)
        }
    }

    /// Moves the scroll bar itself, where the app lets it be moved.
    private static func bar(_ dir: String, _ p: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success else { return false }
        var at = hit
        for _ in 0..<40 {
            guard let e = at else { return false }
            if let b = e.element(["left", "right"].contains(dir) ? "AXHorizontalScrollBar" : "AXVerticalScrollBar"), let v = (b.any("AXValue") as? NSNumber)?.doubleValue {
                let to = switch dir { case "top": 0.0; case "bottom": 1.0; case "up", "left": max(0, v - 0.25); default: min(1, v + 0.25) }
                return to != v && AXUIElementSetAttributeValue(b, "AXValue" as CFString, NSNumber(value: to)) == .success
            }
            at = e.element("AXParent")
        }
        return false
    }

    // MARK: Keys. They go straight to the target app, so they can't land in another one.

    static func type(_ text: String, pid: pid_t) throws {
        try forward(pid)
        // Long text goes in bundles, which text fields accept. Everything else is one key at a time, like a person.
        let bundle = text.utf16.count > 160 ? 20 : 1
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            // A web page needs a moment to take in the text, or Return sends an empty field.
            if i > 0 { usleep(90_000); tap(CGKeyCode(kVK_Return), [], pid) }
            var run = "", code: CGKeyCode = 0
            var flags: CGEventFlags = []
            func flush() {
                guard !run.isEmpty else { return }
                let u = Array(run.utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                    e?.flags = flags
                    e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                    e?.postToPid(pid)
                }
                run = ""
                usleep(bundle == 1 ? 900 : 2500)
            }
            for c in line {
                if bundle == 1 {
                    let k = String(c)
                    if let n = layout[k] { code = n; flags = [] } else if let n = shifted[k] { code = n; flags = .maskShift } else { code = 0; flags = [] }
                    run = k; flush()
                } else {
                    if run.utf16.count + c.utf16.count > bundle { flush() }
                    run.append(c)
                }
            }
            flush()
        }
    }

    static func set(_ it: Item, _ text: String, in s: Snapshot) throws {
        if it.marks.contains("password") { throw Miss("password fields are for the user to fill in") }
        if it.role == "slider" { try slide(it, text); return }
        try click(it, .single, in: s)
        if it.el.any("AXFocused") as? Bool != true {
            guard let f = it.el.frame else { throw Miss("that field is gone") }
            try mouse(CGPoint(x: f.midX, y: f.midY), .single, pid: s.pid)
            usleep(30000)
        }
        try key("cmd+a", pid: s.pid)
        if text.isEmpty { tap(CGKeyCode(kVK_Delete), [], s.pid) } else { try type(text, pid: s.pid) }
    }

    /// `cmd+shift+n`, `return`, `down x3`
    static func key(_ combo: String, pid: pid_t) throws {
        var s = combo.lowercased().trimmingCharacters(in: .whitespaces)
        var times = 1
        if let r = s.range(of: #"\s+x?(\d+)$"#, options: .regularExpression) {
            times = min(50, Int(s[r].filter(\.isNumber)) ?? 1)
            s.removeSubrange(r)
        }
        var flags: CGEventFlags = []
        var parts = s.split(whereSeparator: { $0 == "+" || $0 == " " }).map(String.init)
        if s.hasSuffix("+"), s.count > 1 || parts.isEmpty { parts.append("+") }
        guard let last = parts.popLast() else { throw Miss("unknown key \(combo)") }
        for m in parts {
            switch m {
            case "cmd", "command", "meta", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "opt", "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: throw Miss("unknown key \(combo)")
            }
        }
        let code: CGKeyCode
        if let k = special[last] { code = CGKeyCode(k) }
        else if last.count == 1, let k = layout[last] { code = k }
        else if last.count == 1, flags.isEmpty { for _ in 0..<times { try type(last, pid: pid) }; return }
        else { throw Miss("unknown key \(combo)") }
        try forward(pid)
        for _ in 0..<times { tap(code, flags, pid) }
    }

    private static func tap(_ code: CGKeyCode, _ flags: CGEventFlags, _ pid: pid_t) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.postToPid(pid)
        }
        usleep(6000)
    }

    private static let special: [String: Int] = [
        "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "backspace": kVK_Delete,
        "forwarddelete": kVK_ForwardDelete, "escape": kVK_Escape, "esc": kVK_Escape, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6, "f11": kVK_F11, "f12": kVK_F12,
    ]

    /// Letter to key code for the keyboard in use, so shortcuts also work on German or French layouts.
    static var layout: [String: CGKeyCode] = [:], shifted: [String: CGKeyCode] = [:]
    @MainActor static func learnLayout() {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var maps: [[String: CGKeyCode]] = [[:], [:]]
        data.withUnsafeBytes { b in
            let l = b.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            for shift in 0...1 { for code in UInt16(0)..<UInt16(51) {
                var dead: UInt32 = 0, n = 0
                var c = [UniChar](repeating: 0, count: 4)
                if UCKeyTranslate(l, code, UInt16(kUCKeyActionDown), shift == 1 ? UInt32(shiftKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &c) == noErr, n > 0 {
                    let s = String(utf16CodeUnits: c, count: n)
                    if maps[shift][s] == nil { maps[shift][s] = code }
                }
            } }
        }
        layout = maps[0]; shifted = maps[1]
    }

    // MARK: Menus, pressed without opening them

    static func menu(_ path: String, pid: pid_t) throws {
        let parts = path.split(separator: ">").map { norm(String($0)) }
        guard let bar = AXUIElementCreateApplication(pid).element("AXMenuBar") else { throw Miss("this app has no menu bar") }
        var at = bar
        for (i, want) in parts.enumerated() {
            var kids = at.elements("AXChildren")
            if i > 0, let m = kids.first(where: { $0.string("AXRole") == "AXMenu" }) { kids = m.elements("AXChildren") }
            let titled = kids.map { ($0, norm($0.string("AXTitle") ?? "")) }
            guard let next = titled.first(where: { $0.1 == want }) ?? titled.first(where: { !$0.1.isEmpty && $0.1.hasPrefix(want) }) else {
                throw Miss("no menu item \"\(want)\". Here: " + titled.map(\.1).filter { !$0.isEmpty }.prefix(30).joined(separator: ", "))
            }
            at = next.0
        }
        if at.any("AXEnabled") as? Bool == false { throw Miss("that menu item is off right now") }
        AXUIElementSetMessagingTimeout(at, 0.5)
        let e = AXUIElementPerformAction(at, kAXPressAction as CFString)
        if e != .success, e != .cannotComplete { throw Miss("the menu item did not respond") }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Opening apps and pages

enum Apps {
    static let all: [String: URL] = {
        var m: [String: URL] = [:]
        let fm = FileManager.default
        for dir in ["/System/Library/CoreServices", "/System/Applications/Utilities", "/System/Applications", "/Applications/Utilities", "/Applications", NSHomeDirectory() + "/Applications"] {
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".app") {
                if dir.hasSuffix("CoreServices"), f != "Finder.app" { continue }
                m[String(f.dropLast(4)).lowercased()] = URL(fileURLWithPath: dir + "/" + f)
            }
        }
        if let v = m["visual studio code"] { m["vs code"] = v; m["vscode"] = v }
        if let v = m["google chrome"] { m["chrome"] = v }
        if let v = m["system settings"] { m["settings"] = v; m["system preferences"] = v }
        return m
    }()

    static func find(_ name: String) -> URL? {
        let n = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .\"'"))
        let key = n.hasSuffix(".app") ? String(n.dropLast(4)) : n
        if let u = all[key] { return u }
        guard key.count > 2 else { return nil }
        return all.filter { $0.key.hasPrefix(key) }.min { $0.key.count < $1.key.count }?.value
            ?? all.filter { $0.key.contains(key) }.min { $0.key.count < $1.key.count }?.value
    }

    /// Apps that sound like it: "bamboo studio" is BambuStudio.
    static func close(_ name: String) -> [String] {
        func bare(_ s: String) -> [Character] { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let a = bare(name)
        guard a.count > 3 else { return [] }
        return all.values.map { $0.deletingPathExtension().lastPathComponent }.map { n in
            let b = bare(n)
            var row = Array(0...b.count)
            for (i, x) in a.enumerated() {
                var next = [i + 1]
                for (j, y) in b.enumerated() { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1))) }
                row = next
            }
            return (n, row[b.count])
        }.filter { $0.1 <= max(1, a.count / 4) }.sorted { $0.1 < $1.1 }.prefix(3).map(\.0)
    }

    /// "open safari" needs no model at all.
    static func instant(_ goal: String) -> String? {
        let g = goal.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        for v in ["open up ", "open the ", "open ", "launch ", "switch to ", "go to "] where g.hasPrefix(v) {
            var n = String(g.dropFirst(v.count))
            if n.hasSuffix(" app") { n = String(n.dropLast(4)) }
            return all[n] == nil ? nil : n
        }
        return nil
    }

    /// "example.com in Crest" picks the browser. Only for web pages.
    static func split(_ what: String) -> (String, URL?) {
        let w = what.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        guard let r = w.range(of: " in ", options: [.backwards, .caseInsensitive]), let b = all[w[r.upperBound...].lowercased()] else { return (w, nil) }
        let page = String(w[..<r.lowerBound])
        guard page.contains("."), !page.hasPrefix("/"), !page.hasPrefix("~"), !page.contains(" ") else { return (w, nil) }
        return (page, b)
    }

    static func open(_ what: String) async throws -> NSRunningApplication? {
        let c = NSWorkspace.OpenConfiguration()
        let (w, browser) = split(what)
        var app: NSRunningApplication?
        var page: String?
        if let u = find(w), !w.contains("/"), !(w.contains(".") && !w.lowercased().hasSuffix(".app") && all[w.lowercased()] == nil) {
            app = try? await NSWorkspace.shared.openApplication(at: u, configuration: c)
        } else if w.hasPrefix("~") || w.hasPrefix("/") {
            let p = (w as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: p) else { throw Miss("there is no file at \(w)") }
            var dir: ObjCBool = false
            FileManager.default.fileExists(atPath: p, isDirectory: &dir)
            let ext = (p as NSString).pathExtension.lowercased()
            if !dir.boolValue, FileManager.default.isExecutableFile(atPath: p) || ["command", "sh", "tool", "terminal", "pkg", "scpt", "workflow", "jar"].contains(ext) {
                throw Miss("scripts and installers are for the user to open")
            }
            app = try? await NSWorkspace.shared.open(URL(fileURLWithPath: p), configuration: c)
        } else {
            let s = w.contains("://") || w.hasPrefix("mailto:") ? w : "https://" + w
            guard w.contains("."), !w.contains(" ") || w.contains("://"), let u = URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
                  ["http", "https", "mailto", "x-apple.systempreferences"].contains(u.scheme?.lowercased() ?? "") else {
                let near = close(w)
                throw Miss("no app or page called \(w)" + (near.isEmpty ? "" : ". Closest on this Mac: \(near.joined(separator: ", "))"))
            }
            if let browser {
                guard u.scheme?.hasPrefix("http") == true else { throw Miss("only web pages can be opened in a chosen browser") }
                app = try? await NSWorkspace.shared.open([u], withApplicationAt: browser, configuration: c)
            } else { app = try? await NSWorkspace.shared.open(u, configuration: c) }
            if u.scheme?.hasPrefix("http") == true { page = u.host?.replacingOccurrences(of: "www.", with: "") }
        }
        guard let app else { throw Miss("\(w) did not open") }
        // Ready means in front with a window. No fixed delays.
        let start = Date()
        while Date().timeIntervalSince(start) < 6, !Task.isCancelled {
            if app.isFinishedLaunching, app.isActive {
                let el = AXUIElementCreateApplication(app.processIdentifier)
                if el.element("AXFocusedWindow") != nil || Date().timeIntervalSince(start) > 2.5 { break }
            } else if app.isFinishedLaunching, Date().timeIntervalSince(start) > 0.4 { app.activate() }
            try? await Task.sleep(for: .milliseconds(20))
        }
        Screen.wake(app)
        // For a web address, wait for that page and not just for the browser.
        if let page {
            var old: String?
            let start = Date()
            while Date().timeIntervalSince(start) < 3, !Task.isCancelled {
                let now = Screen.read(app).url
                if old == nil { old = now }
                if now.contains(page) || (!now.isEmpty && now != old) { break }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        return app
    }
}
