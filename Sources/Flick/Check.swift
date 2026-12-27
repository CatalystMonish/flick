import AppKit
import ScreenCaptureKit
import SwiftUI
import WebKit

/// `Flick --check`: rules that need no screen, no microphone and no Claude.
@MainActor
enum Check {
    private static var bad = 0, n = 0
    private static func that(_ ok: Bool, _ what: @autoclosure () -> String) { n += 1; if !ok { bad += 1; print("FAIL", what()) } }

    static func rules() {
        // Lines from Claude
        for (line, want) in [
            ("box 12 Click here", #"mark(Flick.Ink.Kind.box, Flick.Act.Place.ids(ClosedRange(12...12), words: nil), "Click here")"#),
            ("box 3-7", #"mark(Flick.Ink.Kind.box, Flick.Act.Place.ids(ClosedRange(3...7), words: nil), "")"#),
            ("highlight 9 \"4 May\" The date", #"mark(Flick.Ink.Kind.highlight, Flick.Act.Place.ids(ClosedRange(9...9), words: Optional("4 May")), "The date")"#),
            ("highlight 9 \"4 May\"", #"mark(Flick.Ink.Kind.highlight, Flick.Act.Place.ids(ClosedRange(9...9), words: Optional("4 May")), "")"#),
            ("label 4 \"Your inbox\"", #"mark(Flick.Ink.Kind.label, Flick.Act.Place.ids(ClosedRange(4...4), words: nil), "Your inbox")"#),
            ("label 4 3 new mails", #"mark(Flick.Ink.Kind.label, Flick.Act.Place.ids(ClosedRange(4...4), words: nil), "3 new mails")"#),
            ("box 10, 20, 300, 40 The menu", #"mark(Flick.Ink.Kind.box, Flick.Act.Place.area((10.0, 20.0, 300.0, 40.0)), "The menu")"#),
            ("label 100,200 Here", #"mark(Flick.Ink.Kind.label, Flick.Act.Place.area((86.0, 186.0, 28.0, 28.0)), "Here")"#),
            ("write top-left Hello there", #"write(Flick.Ink.Side.spot(x: -1, y: -1), "Hello there")"#),
            ("write bottom One\\nTwo", #"write(Flick.Ink.Side.spot(x: 0, y: 1), "One\nTwo")"#),
            ("write Rightly so", #"write(Flick.Ink.Side.spot(x: 1, y: -1), "Rightly so")"#),
            ("write 300,200 Look", #"write(Flick.Ink.Side.at((300.0, 200.0)), "Look")"#),
            ("drag 12 to 15", "drag(Flick.Act.Spot.id(12), Flick.Act.Goal.spot(Flick.Act.Spot.id(15)))"),
            ("drag 12 by 0,-200", "drag(Flick.Act.Spot.id(12), Flick.Act.Goal.by((0.0, -200.0)))"),
            ("drag 10,20 to 10,400", "drag(Flick.Act.Spot.point((10.0, 20.0)), Flick.Act.Goal.spot(Flick.Act.Spot.point((10.0, 400.0))))"),
            ("drag 10, 20 10, 400", "drag(Flick.Act.Spot.point((10.0, 20.0)), Flick.Act.Goal.spot(Flick.Act.Spot.point((10.0, 400.0))))"),
            ("look", "look(all: false)"), ("look screen", "look(all: true)"), ("clear", "clear"),
            ("click 12", "click(Flick.Act.Spot.id(12), Flick.Act.Press.single)"), ("scroll down 4", #"scroll("down", Optional(4))"#),
        ] { let got = Act(line).map { "\($0)" } ?? "nothing"; that(got == want, "\(line)\n   got  \(got)\n   want \(want)") }
        for x in ["box here", "drag 12", "drag 100,200", "drag 12 by 40", "label", "write"] { that(Act(x) == nil, "\(x) should not be an action") }

        // Clearing without Claude
        for x in ["clear", "Clear the screen.", "clear your notes", "Remove the boxes", "wipe everything", "hide those labels please"] { that(Ink.clears(x), "\(x) should clear") }
        for x in ["delete the notes", "remove the note about Lisbon", "clear my calendar", "clear the cart", "hide the dock"] { that(!Ink.clears(x), "\(x) should go to Claude") }

        // Labels: on the screen, off the marks and off each other
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), tag = CGSize(width: 150, height: 29)
        func lay(_ rs: [CGRect], _ side: Bool, _ what: String) {
            let got = Ink.lay(rs.map { ($0, tag, side) }, in: screen)
            for (i, g) in got.enumerated() {
                that(screen.contains(g), "\(what): label \(i) leaves the screen \(g)")
                for (j, r) in rs.enumerated() { that(!r.intersects(g), "\(what): label \(i) covers thing \(j)") }
                for j in 0..<i { that(!got[j].intersects(g), "\(what): labels \(j) and \(i) overlap") }
            }
        }
        for side in [true, false] {
            lay([CGRect(x: 600, y: 400, width: 90, height: 28)], side, "one")
            lay([CGRect(x: 0, y: 0, width: 60, height: 24), CGRect(x: 1390, y: 0, width: 50, height: 24), CGRect(x: 0, y: 880, width: 60, height: 20), CGRect(x: 1390, y: 880, width: 50, height: 20)], side, "corners")
            lay((0..<8).map { CGRect(x: 300, y: 200 + $0 * 30, width: 200, height: 24) }, side, "list")
            lay((0..<6).map { CGRect(x: 300 + $0 * 70, y: 40, width: 60, height: 24) }, side, "toolbar")
        }
        let huge = Ink.lay([(screen, tag, false)], in: screen)[0]
        that(screen.contains(huge), "a box around everything keeps its label inside")

        // Obeying without the name
        func hear(_ t: String, _ all: Bool, _ now: Gate.Moment, _ want: Gate.Verdict) {
            var g = Gate(); g.all = all
            let v = g.judge(t, loud: 0.05, now); that(v == want, "\(all ? "all" : "named") \(now) “\(t)” gave \(v), wanted \(want)")
        }
        hear("Put my notes from today in one list.", true, .idle, .command("Put my notes from today in one list."))
        hear("Put my notes from today in one list.", false, .idle, .ignore)
        hear("Flick, open Safari.", true, .idle, .command("open Safari."))
        hear("Stop.", true, .working, .stop); hear("Stop listening.", true, .idle, .sleep)
        hear("Yes.", true, .confirming, .yes); hear("Yes.", false, .confirming, .ignore); hear("No.", true, .confirming, .no)
        hear("The second one.", true, .asking, .answer("The second one.")); hear("The other window.", true, .working, .command("The other window."))
        for x in ["Hmm.", "Uh", "you", ".", "", "Mm"] { hear(x, true, .idle, .ignore) }
        var g = Gate(); g.all = true; _ = g.judge("Flick, open Safari", loud: 0.2, .idle)
        that(g.judge("Scroll down", loud: 0.03, .idle) == .command("Scroll down"), "a quiet voice also counts when alone")
        g.all = false; that(g.judge("Scroll down", loud: 0.03, .idle) == .ignore, "a far voice is dropped again with the switch off")
        print("\(n - bad) of \(n) right")
    }

    // MARK: On the screen, in a window of its own

    private final class Tile: NSView {
        var grab = NSPoint.zero
        override func draw(_: NSRect) { NSColor.systemTeal.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { grab = convert(e.locationInWindow, from: nil) }
        override func mouseDragged(with e: NSEvent) { let p = superview!.convert(e.locationInWindow, from: nil); setFrameOrigin(NSPoint(x: p.x - grab.x, y: p.y - grab.y)) }
    }
    private final class Press: NSObject { var n = 0; @objc func go() { n += 1 } }

    /// Waits until the person at the Mac has their hands off it.
    private static func still() async -> Bool {
        let start = Date()
        while Date().timeIntervalSince(start) < 30 {
            let idle = [CGEventType.mouseMoved, .leftMouseDown, .keyDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
            if idle > 0.8 { return true }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return false
    }
    static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private static func off(_ f: @escaping @Sendable () throws -> Void) async -> String {
        do { try await Task.detached { try f() }.value; return "ok" } catch { return (error as? Miss)?.why ?? "\(error)" }
    }
    static let grey = CGColor(gray: 0.62, alpha: 1)
    static func photo(_ name: String, _ w: NSWindow, on back: CGColor = grey) async {
        guard let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let at = Optional(Ink.flip(w.frame)), let d = c.displays.first(where: { $0.frame.contains(CGPoint(x: at.midX, y: at.midY)) }) else { print("no picture"); return }
        let k = SCStreamConfiguration(); k.width = Int(d.frame.width) * 2; k.height = Int(d.frame.height) * 2; k.showsCursor = false; k.backgroundColor = back
        let f = SCContentFilter(display: d, including: c.windows.filter { $0.owningApplication?.processID == getpid() })
        if let g = try? await SCScreenshotManager.captureImage(contentFilter: f, configuration: k) { try? NSBitmapImageRep(cgImage: g).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: name)) }
    }

    static func ink(_ folder: String) async {
        Hands.testing = true
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 480), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        w.title = "Flick drawing test"; w.level = .floating; w.center()
        let v = w.contentView!, press = Press()
        for (i, t) in ["Save", "Cancel"].enumerated() { let b = NSButton(title: t, target: press, action: #selector(Press.go)); b.frame = NSRect(x: 30 + i * 110, y: 20, width: 90, height: 32); v.addSubview(b) }
        let slider = NSSlider(value: 20, minValue: 0, maxValue: 100, target: nil, action: nil); slider.frame = NSRect(x: 260, y: 22, width: 180, height: 28); slider.setAccessibilityLabel("Volume"); v.addSubview(slider)
        let tile = Tile(frame: NSRect(x: 480, y: 16, width: 44, height: 44)); tile.setAccessibilityElement(true); tile.setAccessibilityRole(.button); tile.setAccessibilityLabel("Tile"); v.addSubview(tile)
        let sv = NSTextView.scrollableTextView(); sv.frame = NSRect(x: 20, y: 80, width: 280, height: 380); v.addSubview(sv)
        let tv = sv.documentView as! NSTextView; tv.font = .systemFont(ofSize: 14)
        tv.string = "Plans for the trip\n\nWe meet on 4 May at the station and go on from there.\n\n" + (1...60).map { "Line \($0) of the plan" }.joined(separator: "\n")
        let web = WKWebView(frame: NSRect(x: 320, y: 80, width: 280, height: 380)); v.addSubview(web)
        web.loadHTMLString("<body style='font:15px system-ui;background:#fff;color:#111'><h3>Bill</h3><p>The total is 42 euros and it is due on Friday.</p><button>Pay later</button>" + String(repeating: "<p>More text</p>", count: 40), baseURL: nil)
        w.orderFrontRegardless()
        let me = NSRunningApplication.current
        Screen.wake(me); await wait(1300)
        func read() async -> Snapshot { await Task.detached { Screen.read(me) }.value }
        var s = await read()
        func id(_ l: String) -> Int { (s.items.firstIndex { $0.label.contains(l) || $0.value.contains(l) } ?? -1) + 1 }
        func rect(_ i: Int) -> CGRect { Ink.shared.marks.indices.contains(i) ? Ink.shared.marks[i].rect : .null }
        func close(_ a: CGRect, _ b: CGRect?) -> Bool { b.map { abs(a.minX - $0.minX) + abs(a.minY - $0.minY) + abs(a.width - $0.width) + abs(a.height - $0.height) < 3 } ?? false }
        func run(_ line: String) -> String {
            let t = Date()
            do {
                switch Act(line) {
                case .mark(let k, let p, let x)?: try Ink.shared.mark(k, p, x, in: s, view: { CGPoint(x: s.frame.minX + $0.x, y: s.frame.minY + $0.y) }, scale: 1)
                case .write(let at, let x)?: Ink.shared.write(x, at, near: s.frame)
                default: return "not understood"
                }
                return "\(Int(Date().timeIntervalSince(t) * 1000)) ms"
            } catch { return "failed: \((error as? Miss)?.why ?? "\(error)")" }
        }
        let save = id("Save"), text = id("4 May"), bill = id("42 euros"), cancel = id("Cancel")
        print("found", save, cancel, text, bill, "of", s.items.count)
        let lines = ["box \(save) Click here to keep it", "label \(cancel) Throws it away", "highlight \(text) \"4 May\" The date", "highlight \(bill) \"42 euros\" What you owe",
                     "write top-right **Your bill**\\nIt is 42 euros and due on Friday. You can pay it from the page on the right.\\n- Save keeps your notes\\n- Cancel drops them", "write bottom You meet on 4 May at the station."]
        // "host" only shows the window, so a second Flick can look at it from outside.
        if folder == "host" { await wait(7000); return }
        for l in lines { print("  \(l.prefix(44))  \(run(l))"); await wait(90) }
        await wait(500)
        that(close(rect(0), s[save]?.el.frame), "the box is not on Save")
        that(rect(2).width < 70 && rect(2).height < 30, "4 May: marked more than the words, \(rect(2))")
        print("  words in a web page: marked \(Int(rect(3).width)) wide, the paragraph is \(Int(s[bill]?.frame.width ?? 0))")
        that(Ink.shared.marks.allSatisfy(\.shown), "something is hidden that should show")
        await photo("\(folder)/one.png", w)

        // Moving the window takes the drawings along
        let was = rect(0)
        w.setFrameOrigin(NSPoint(x: w.frame.minX + 90, y: w.frame.minY + 40)); await wait(300)
        that(abs(rect(0).minX - was.minX - 90) < 2 && abs(rect(0).minY - was.minY + 40) < 2, "the box did not follow the window: \(was) to \(rect(0))")
        let c0 = clock(); await wait(1000); print("  following four things costs \(Int(Double(clock() - c0) / Double(CLOCKS_PER_SEC) * 100))% of one core")

        // Scrolling, sliders, dragging and clicking under a note need the pointer for a moment
        s = await read()
        let snap = s
        if await still() {
            let field = s[text]!, p = CGPoint(x: field.el.scroller()!.frame!.midX, y: field.el.scroller()!.frame!.midY)
            let y0 = rect(2).minY
            print("  scroll down:", await off { try Hands.scroll("down", at: [p], by: 380, in: snap) }); await wait(350)
            that(!Ink.shared.marks[2].shown || rect(2).minY != y0, "4 May did not move or hide when scrolled")
            print("  at", Int(sv.contentView.bounds.minY), "of", Int(tv.frame.height - 380))
            print("  scroll top:", await off { try Hands.scroll("top", at: [p], by: 380, in: snap) }, "at", Int(sv.contentView.bounds.minY)); await wait(150); print("  at", Int(sv.contentView.bounds.minY)); await wait(300); print("  at", Int(sv.contentView.bounds.minY))
            that(Ink.shared.marks[2].shown && abs(rect(2).minY - y0) < 2, "4 May did not come back, \(y0) and \(rect(2).minY)")
            print("  scroll top again:", await off { try Hands.scroll("top", at: [p], by: 380, in: snap) }, "at", Int(sv.contentView.bounds.minY)); await wait(300); print("  at", Int(sv.contentView.bounds.minY))
        } else { print("  SKIPPED scrolling, the Mac was in use") }
        let vol = s[id("Volume")]!
        print("  set slider to 70:", await off { try Hands.set(vol, "70", in: snap) }, slider.doubleValue); that(abs(slider.doubleValue - 70) < 1, "slider")
        if await still() {
            let t0 = tile.frame.origin, f = s[id("Tile")]!.el.frame!, a = CGPoint(x: f.midX, y: f.midY)
            print("  drag tile:", await off { try Hands.drag(a, CGPoint(x: a.x + 40, y: a.y - 10), pid: getpid()) }); await wait(80)
            that(abs(tile.frame.minX - t0.x - 40) < 2 && abs(tile.frame.minY - t0.y - 10) < 2, "tile went from \(t0) to \(tile.frame.origin)")
        } else { print("  SKIPPED dragging, the Mac was in use") }
        // A note on top of the button must not swallow the click
        let b = s[save]!.el.frame!
        Ink.shared.write("On top of the button", .at(CGPoint(x: b.minX - 30, y: b.minY - 10)), near: s.frame); await wait(250)
        that(Ink.flip(Ink.shared.notes.last!.card).intersects(b), "the note is not over the button")
        if await still() { print("  click under a note:", await off { try Hands.mouse(CGPoint(x: b.midX, y: b.midY), .single, pid: getpid()) }); for _ in 0..<20 where press.n == 0 { await wait(60) }; that(press.n == 1, "the button was pressed \(press.n) times") } else { print("  SKIPPED the click") }
        that(Ink.shared.notes.allSatisfy { !$0.ignoresMouseEvents }, "notes stay unclickable afterwards")
        await photo("\(folder)/two.png", w)

        // Gone means gone
        w.orderOut(nil); await wait(400)
        that(Ink.shared.marks.allSatisfy { !$0.shown }, "drawings stay after their window is hidden")
        Ink.shared.clear(); that(Ink.shared.empty && NSApp.windows.filter { $0.isVisible && $0.level == Ink.level }.isEmpty, "something is left after clearing")
        print("\(n - bad) of \(n) right")
    }

    /// Can the app say where single words are? Prints numbers only, never what the app shows.
    static func words(_ pid: String) async {
        guard let app = NSRunningApplication(processIdentifier: Int32(pid) ?? 0) else { print("no such app"); return }
        Screen.wake(app); await wait(400)
        let s = await Task.detached { Screen.read(app) }.value
        var tried = 0, found = 0, inside = 0
        for i in s.items where i.isText || i.role == "field" {
            let ws = (i.isText ? i.label : i.value).split(separator: " ").filter { $0.count > 3 && $0.allSatisfy(\.isLetter) }
            guard ws.count > 2, tried < 25 else { continue }
            tried += 1
            if let f = i.el.frame(of: String(ws[ws.count / 2])) { found += 1; if i.frame.insetBy(dx: -3, dy: -3).contains(f), f.width < i.frame.width * 0.9 || i.frame.height > 40 { inside += 1 } }
        }
        print("\(app.localizedName ?? "?"): \(s.items.count) items, single words found in \(found) of \(tried) texts, \(inside) in the right place")
    }

    /// Scrolls, slides and drags in another app: `--hands <pid> <file it reports to>`.
    static func hands(_ a: [String]) async {
        Hands.testing = true
        guard let app = NSRunningApplication(processIdentifier: Int32(a[0]) ?? 0) else { print("no such app"); return }
        func last(_ w: String) -> String { (try? String(contentsOfFile: a[1], encoding: .utf8))?.split(separator: "\n").last { $0.hasPrefix(w) }.map { String($0.dropFirst(w.count + 1)) } ?? "0" }
        func read() async -> Snapshot { await Task.detached { Screen.read(app) }.value }
        var ok = 0, tries = 0
        for (dir, spots) in [("down", [0.5]), ("down", [0.8]), ("top", [0.5]), ("down", [0.3]), ("bottom", [0.5]), ("top", [0.5]), ("down", [0.5, 0.75, 0.3]), ("top", [0.5])] {
            guard await still() else { print("SKIPPED, the Mac was in use"); return }
            let s = await read(), y = last("y"), t = Date(), ps = spots.map { CGPoint(x: s.frame.midX, y: s.frame.minY + s.frame.height * $0) }
            let r = await off { try Hands.scroll(dir, at: ps, by: s.frame.height, in: s) }, ms = Int(Date().timeIntervalSince(t) * 1000)
            await wait(450); tries += 1; if last("y") != y { ok += 1 }
            print("  scroll \(dir) at \(spots[0]): \(r), \(y) to \(last("y")), \(ms) ms")
        }
        print("scrolled \(ok) of \(tries)")
        let s = await read()
        guard let slider = s.items.first(where: { $0.role == "slider" }) else { print("no slider in", s.items.map(\.role)); return }
        for to in ["0.8", "0.3", "0.55"] { let t = Date(), r = await off { try Hands.set(slider, to, in: s) }, ms = Int(Date().timeIntervalSince(t) * 1000); await wait(150); print("  set slider to \(to): \(r), the app says", last("slider"), "\(ms) ms") }
        guard await still(), let f = slider.el.frame else { print("SKIPPED dragging"); return }
        print("  drag slider to a quarter:", await off { try Hands.drag(CGPoint(x: f.minX + f.width * 0.8, y: f.midY), CGPoint(x: f.minX + f.width * 0.25, y: f.midY), pid: app.processIdentifier) }); await wait(300); print("   now", last("slider"))
        guard await still() else { print("SKIPPED the tile"); return }
        _ = await off { try Hands.scroll("down", at: [CGPoint(x: s.frame.midX, y: s.frame.midY)], by: 200, in: s) }; await wait(300)
        guard await still(), let l = slider.el.frame else { return }
        let g = CGRect(x: l.midX - 30, y: l.maxY + 14, width: 60, height: 60) // the tile sits under the slider
        print("  drag tile by 60, 0:", await off { try Hands.drag(CGPoint(x: g.midX, y: g.midY), CGPoint(x: g.midX + 60, y: g.midY), pid: app.processIdentifier) }); await wait(200); print("   now", last("tile"))
    }

    /// The parts of the setup that talk to others, against `checks/server.py` on this Mac. Needs FLICK_HOME, so nothing real is touched.
    static func parts(_ server: URL) async {
        guard ProcessInfo.processInfo.environment["FLICK_HOME"] != nil, server.host() == "127.0.0.1" else { return print("Set FLICK_HOME and use 127.0.0.1") }
        n = 0; bad = 0
        typealias D = Claude.Direct
        Claude.prefs = UserDefaults(suiteName: "flick.test")!
        D.base = server
        let c = Checks()

        // Keychain, under a name of its own
        Claude.Key.service = "com.catalystmeher.flick.test"
        that(Claude.Key.value == nil, "starts without a key")
        that(Claude.Key.save("sk-ant-test-1") && Claude.Key.value == "sk-ant-test-1", "key is kept")
        that(Claude.Key.save("sk-ant-test-2") && Claude.Key.value == "sk-ant-test-2", "key is replaced")
        Claude.Key.save(nil); that(Claude.Key.value == nil, "key is gone")

        // Key check
        func check(_ k: String) async -> String { await Claude.Key.check(k) ?? "ok" }
        await that(check("hello").hasPrefix("That doesn't look like"), "not a key")
        await that(check("sk-ant-good") == "ok", "good key")
        await that(check("sk-ant-bad") == "Claude didn't accept this API key.", "bad key")
        await that(check("sk-ant-away").contains("(307)"), "a redirect isn't followed")
        c.way = .key; c.use(key: " sk-ant-good\n")
        for _ in 0..<40 where c.checking { await wait(50) }
        that(c.keyed && c.claude && c.trouble.isEmpty && Claude.Key.value == "sk-ant-good", "pasted key is trimmed, checked and used")
        that(Claude.open(.fast) is D, "requests go through the key")
        c.dropKey(); that(!c.keyed, "key can be dropped")

        // Conversations. The server answers by the word in the request and checks headers and history itself.
        Claude.Key.known = .some("sk-ant-good")
        func say(_ t: Talk?, _ w: String) async -> String {
            guard let t else { return "no session" }
            var all: [String] = []
            do { for try await l in t.send(w) { all.append(l) }; return all.joined(separator: "|") } catch { return ((all + ["!" + ((error as? Miss)?.why ?? "\(error)")]).joined(separator: "|")) }
        }
        for s in [Claude.Speed.fast, .balanced] {
            let t = Claude.open(s)
            await that(say(t, "lines") == "open Notes|type 3 Grüße 👋|done", "lines arrive whole, \(s)")
            await that(say(t, "again") == "history ok", "the whole conversation goes back unchanged, \(s)")
            t?.close(); that(t?.alive == false, "closed")
        }
        let f = Claude.open(.balanced)
        await that(say(f, "fallback") == "open Mail", "another model takes over"); await that(say(f, "again") == "history ok", "its history is right")
        await that(say(Claude.open(.fast), "refuse") == "!Claude declined this one.", "refusal")
        await that(say(Claude.open(.fast), "busy") == "back again", "waits and tries again")
        await that(say(Claude.open(.fast), "budget") == "!Your API account has used up its budget for this month.", "spend limit")
        await that(say(Claude.open(.fast), "noretry") == "!Claude is busy right now. Try again in a moment.", "doesn't insist")
        await that(say(Claude.open(.fast), "event").hasSuffix("!Overloaded"), "error in the middle")
        await that(say(Claude.open(.fast), "cut").contains("!"), "broken connection is noticed")
        let stop = Claude.open(.fast), began = Date()
        let job = Task { await say(stop, "slow") }; await wait(300); stop?.close(); _ = await job.value
        that(Date().timeIntervalSince(began) < 1.5, "closing stops it at once")
        Claude.Key.known = nil

        // Voice model: a connection that breaks, then goes on where it was; a damaged file; a file picked by hand
        func settle() async { while c.got != nil || c.proving { await wait(50) } }
        Voice.source = server.appending(path: "model"); that(!Voice.installed, "no model yet")
        c.getModel(); await settle(); that(!c.model && c.problem.hasPrefix("The connection dropped"), "break is noticed: \(c.problem)")
        c.getModel(); await settle(); that(c.model && c.problem.isEmpty, "download goes on and is right: \(c.problem)")
        let good = Claude.home.appendingPathComponent("picked.bin"); try? FileManager.default.moveItem(at: Voice.file, to: good); c.look(); that(!c.model, "gone again")
        do { try await c.adopt(good, move: false); that(c.model && FileManager.default.fileExists(atPath: good.path), "own file is copied") } catch { that(false, "own file: \(error)") }
        try? FileManager.default.removeItem(at: Voice.file); try? FileManager.default.removeItem(at: good)
        Voice.source = server.appending(path: "damaged"); c.getModel(); await settle(); that(!c.model && c.problem.contains("damaged"), "damaged file is refused: \(c.problem)")
        that(!FileManager.default.fileExists(atPath: Claude.home.appendingPathComponent("download.part").path), "and thrown away")
        Voice.source = server.appending(path: "nothing"); c.getModel(); await settle(); that(c.problem.contains("(404)"), "missing file: \(c.problem)")

        // Claude Code: missing, installed with a stand-in, signed in
        let stub = Claude.home.appendingPathComponent("bin/claude").path
        c.way = .plan; Claude.places = [stub]; await c.refresh(); that(!c.installed && c.plan == nil && !c.claude, "no Claude Code")
        func put() async { c.installClaude(); while c.installing { await wait(50) } }
        Claude.installer = "exit 7"; await put(); that(!c.installed && !c.trouble.isEmpty, "failed install says so")
        Claude.installer = "set -o pipefail; false | bash"; await put(); that(!c.trouble.isEmpty, "a download that fails isn't a success")
        let mark = Claude.home.appendingPathComponent("signed").path
        Claude.installer = #"mkdir -p "\#((stub as NSString).deletingLastPathComponent)" && printf '%s\n' '#!/bin/bash' 'if [ "$2" = login ]; then sleep 0.4; touch "\#(mark)"; elif [ -e "\#(mark)" ]; then echo "{\"loggedIn\":true,\"subscriptionType\":\"pro\"}"; else echo "{\"loggedIn\":false}"; fi' > "\#(stub)" && chmod +x "\#(stub)""#
        await put(); that(c.installed && c.trouble.isEmpty, "installed: \(c.trouble)")
        await c.ask(); that(c.plan == nil, "not signed in yet")
        c.signIn(); that(c.signingIn != nil, "sign-in started"); await wait(900); await c.ask(); that(c.claude && c.planName == "your Pro plan" && c.signingIn == nil, "signed in: \(c.planName)")
        UserDefaults.standard.removePersistentDomain(forName: "flick.test")
        print("\(n - bad) of \(n) right")
    }
}
