import AppKit
import ScreenCaptureKit
import SwiftUI
import WebKit

/// `Flick --check`: rules that need no screen, no microphone and no Claude.
@MainActor
enum Check {
    private static var bad = 0, n = 0
    private static func that(_ ok: Bool, _ what: @autoclosure () -> String) { n += 1; if !ok { bad += 1; print("FAIL", what()) } }

    static func report() { print("\(n - bad) of \(n) right") }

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
        for (line, want) in [("wait 30", #"wait(30.0, "")"#), ("wait 120 Download complete", #"wait(120.0, "Download complete")"#), ("wait 9999", #"wait(900.0, "")"#),
                             ("click \"WRITE ON\"", #"click(Flick.Act.Spot.named("WRITE ON"), Flick.Act.Press.single)"#)] {
            let got = Act(line).map { "\($0)" } ?? "nothing"; that(got == want, "\(line)\n   got  \(got)\n   want \(want)")
        }
        that(Act("wait") == nil, "wait needs a time")

        // Steps that are certain before the sentence is over. Finder, Safari, Music and Notes are on every Mac.
        for (text, front, want) in [
            ("go go to youtube and", "Safari", "open https://youtube.com in Safari"), ("open safari", "Finder", ""), ("open safari and", "Finder", "open Safari"), ("Open Safari, then", "Finder", "open Safari"), ("open", "Finder", ""),
            ("Flick, open Safari and go to weather.com then check", "Finder", "open Safari|open https://weather.com in Safari"),
            ("can you please open safari and go to youtube and", "Finder", "open Safari|open https://youtube.com in Safari"),
            ("go to youtube and", "Safari", "open https://youtube.com in Safari"), ("go to youtube and", "Finder", ""), ("open youtube in safari and", "Finder", "open https://youtube.com in Safari"),
            ("open notes from yesterday and", "Finder", ""), ("open notes and write", "Finder", "open Notes"), ("don't open safari and", "Finder", ""), ("how do I open safari and", "Finder", ""),
            ("close safari and", "Finder", ""), ("send it and", "Mail", ""), ("open settings and", "Safari", ""), ("open a new tab and", "Safari", "key cmd+t"), ("open a new tab and", "Finder", ""),
            ("scroll down and", "Safari", "scroll down"), ("scroll down to the reviews and", "Safari", ""), ("scroll to the bottom and", "Safari", "scroll bottom"), ("scroll all the way to the top and", "Safari", "scroll top"),
            ("open the safari browser and", "Finder", "open Safari"), ("type open safari and", "Notes", ""), ("play safari and", "Finder", ""), ("open safari extensions and", "Finder", ""),
        ] { let got = Early.read(text, front: front, ended: false).steps.map(\.line).joined(separator: "|"); that(got == want, "early: \(text)\n   got  \(got)\n   want \(want)") }
        do {
            // Word by word, as it is heard. Each step runs once, and only after it was heard the same way twice.
            func run(_ parts: [String]) -> [String] { var e = Early(); return parts.flatMap { e.feed($0, front: "Finder").map(\.line) } }
            that(run(["open", "open safari", "open safari and", "open safari and go", "open safari and go to", "open safari and go to weather.com", "open safari and go to weather.com then", "open safari and go to weather.com then check"]) == ["open Safari", "open https://weather.com in Safari"], "word by word")
            that(run(["open safari and"]).isEmpty, "once is not enough")
            that(run(["open safari and", "open notes and", "open safari and"]).isEmpty, "changing words do nothing")
            that(run(["open safari and", "open safari and go", "open music and go to", "open music and go to youtube then", "open music and go to youtube then x"]) == ["open Safari"], "a word that changes later does nothing twice")
            var e = Early(); that(e.feed("open safari", front: "Finder").isEmpty && e.feed("open safari", front: "Finder", still: true).map(\.line) == ["open Safari"], "a pause finishes it")
            that(Early.covers("Open Safari and go to weather.com.", [.init(line: "open Safari", says: "", app: "Safari"), .init(line: "open https://weather.com in Safari", says: "", app: "Safari")].map { $0 }, front: "Finder"), "all done early")
            that(!Early.covers("Open Safari and go to weather.com and check the rain", [.init(line: "open Safari", says: "", app: "Safari")], front: "Finder"), "more to do")
            that(!Early.covers("Open Safari, no, Notes", [.init(line: "open Safari", says: "", app: "Safari")], front: "Finder"), "a change of mind goes to Claude")
            var h = Early(); that(!h.wantsClaude("go to my github", front: "Finder") && h.wantsClaude("go to my github profile and open", front: "Finder") && !h.wantsClaude("go to my github profile and open the", front: "Finder"), "one head start")
            var d = Early(); that(!d.wantsClaude("delete my last email and open the", front: "Mail") && !d.wantsClaude("send this to alex and open", front: "Mail"), "no head start for things that can't be undone")
        }
        for x in ["stop", "Stop.", "bro stop", "stop playing", "no no stop it", "That's wrong, stop.", "wait, stop the game", "Stop! Stop!"] { that(Gate.stops(x), "stop: \(x)") }
        for x in ["stop the music", "don't stop", "when does it stop", "find the bus stop", "stop when you reach round five", "play it right"] { that(!Gate.stops(x), "not stop: \(x)") }
        for x in ["play Krillion and win with the rarest words", "play every round of this game", "compare all these laptops", "write a reply to every email", "research flights to Lisbon"] { that(Claude.hard(x), "hard: \(x)") }
        for x in ["open Chrome and go to weather.com", "play some music", "close all tabs", "scroll down", "what's the best price here", "turn the volume down and pause the music"] { that(!Claude.hard(x), "easy: \(x)") }
        for x in ["play", "krillian", "keka", "bambu"] { that(Names.plain(x[...]) == (x == "play"), "ordinary word: \(x)") }
        that(Claude.Speed.auto.first == .fast && Claude.Speed.careful.first == .careful, "auto starts fast")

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
        // A yes or no on the screen: more ways to agree, and talk about something else leaves the question up
        for x in ["Yeah, send it please.", "yeah do it bro", "Yes. Send it.", "Okay, go ahead", "Sure, yes"] { hear(x, true, .confirming, .yes) }
        for x in ["No thanks", "no, don't send it", "Nah", "not yet"] { hear(x, true, .confirming, .no) }
        for x in ["Yes, he said.", "Okay so I was telling him", "what's for dinner", "Thank you."] { hear(x, true, .confirming, .ignore) }
        hear("No, make it Friday.", true, .confirming, .command("No, make it Friday.")); hear("Change it to Alex", false, .confirming, .ignore)
        // Pauses: two parts either side of a cough, and a cough alone
        var r = Room(), seen: [String] = []
        func feed(_ secs: Double, _ amp: Float) { for _ in 0..<Int(secs / 0.02) { switch r.feed((0..<320).map { _ in Float.random(in: -amp...amp) }) { case .began: seen.append("began"); case .ended: seen.append("ended"); case .nothing: seen.append("nothing"); case .quiet: break } } }
        feed(1, 0.002); feed(1.5, 0.12); feed(1, 0.002); feed(0.15, 0.12); feed(1.2, 0.002)
        that(seen.count == 4 && seen[1] == "ended" && seen[2] == "began", "a sentence and a cough gave \(seen)")
        // Names for Whisper
        let m = Memory("You asked me to remember\n- You want only the app named \"IINA\" for films.\n- Your accountant is Alex Novak and acornworks.studio is yours.\n- You never want Tuesday calls.")
        let l = Names.list(m, apps: ["Bambu Studio", "Keka"])
        that(["Flick", "IINA", "Alex Novak", "acornworks.studio", "Bambu Studio", "Keka"].allSatisfy(l.contains), "names missing from \(l)")
        that(!l.contains("You") && !l.contains("Tuesday") && !l.contains("The"), "ordinary words among the names \(l)")

        for x in ["Hmm.", "Uh", "you", ".", "", "Mm"] { hear(x, true, .idle, .ignore) }
        var g = Gate(); g.all = true; _ = g.judge("Flick, open Safari", loud: 0.2, .idle)
        that(g.judge("Scroll down", loud: 0.03, .idle) == .command("Scroll down"), "a quiet voice also counts when alone")
        g.all = false; that(g.judge("Scroll down", loud: 0.03, .idle) == .ignore, "a far voice is dropped again with the switch off")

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

    // MARK: Long tasks, with a stand-in for Claude and one for the screen

    private final class Actor_: Talk, @unchecked Sendable {
        let speed: Claude.Speed; var alive = true
        static var said: [(Claude.Speed, String)] = [], play: (Claude.Speed, Int) -> String = { _, _ in "done" }
        private var turn = 0, out: AsyncThrowingStream<String, Error>.Continuation?
        init(_ s: Claude.Speed) { speed = s }
        func send(_ text: String, jpeg: Data?) -> AsyncThrowingStream<String, Error> {
            Actor_.said.append((speed, text)); turn += 1
            let lines = Actor_.play(speed, turn).split(separator: "\n").map(String.init)
            return AsyncThrowingStream { c in
                out = c
                Task { for l in lines { try? await Task.sleep(for: .milliseconds(30)); c.yield(l) }; c.finish() }
            }
        }
        func close() { alive = false; out?.finish(throwing: Miss("cut off")) }
    }

    static func tasks() async {
        func page(_ url: String, _ tabs: Int = 2) -> Snapshot { Snapshot(app: .current, window: nil, frame: .init(x: 0, y: 0, width: 800, height: 600), items: (0..<tabs).map { Item(el: AXUIElementCreateSystemWide(), role: "tab", label: "tab \($0)", value: "", marks: "", frame: .zero) } , text: "url \(url)", url: url, busy: false, ms: 1) }
        var now = page("https://game.example/play")
        Screen.pretend = { var s = now; s.at = Date(); return s }; Hands.testing = true
        Claude.stand = { Actor_($0) }; Hands.touched = .distantPast
        func fresh(_ s: Claude.Speed, _ play: @escaping (Claude.Speed, Int) -> String) -> Agent { let a = Agent(); a.speed = s; Actor_.said = []; Actor_.play = play; now = page("https://game.example/play"); Hands.touched = .distantPast; return a }
        func result(_ a: Agent, _ g: String, known: String? = nil) -> Task<String, Never> { Task { do { return try await a.run(g, known: known) ?? "nothing" } catch { return "error: \((error as? Miss)?.why ?? "\(error)")" } } }
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

        // The user closes the game. It must stop, say so, and not take another step.
        var a = fresh(.fast) { _, _ in "wait 0.2\nwait 0.2\nsee" }
        var r = result(a, "keep going"); await pause(900)
        that(Actor_.said.count > 1, "it plays"); Hands.touched = Date(); now = page("https://mail.example/", 1)
        var t = Date(); var got = await r.value
        that(got.contains("You left the page") && Date().timeIntervalSince(t) < 1.2, "closing the tab stops it: \(got) after \(Date().timeIntervalSince(t)) s")
        var n = Actor_.said.count; await pause(500); that(Actor_.said.count == n, "and it stays stopped")
        // In the middle of a long wait too
        a = fresh(.fast) { _, _ in "wait 60" }; r = result(a, "wait for it"); await pause(500); Hands.touched = Date(); now = page("https://mail.example/", 1); t = Date(); got = await r.value
        that(got.contains("You left the page") && Date().timeIntervalSince(t) < 1.2, "also while waiting: \(got)")
        // Another tab of the same site is in front now
        a = fresh(.fast) { _, _ in "wait 60" }; r = result(a, "wait for it"); await pause(500); Hands.touched = Date(); now = page("https://game.example/packs", 1); got = await r.value
        that(got.contains("You left the page"), "a closed tab with the same site behind it: \(got)")
        // An ad opens by itself: go back and carry on
        a = fresh(.fast) { _, n in n < 3 ? "wait 0.2\nsee" : "done finished" }; r = result(a, "keep going"); await pause(150); now = page("https://ads.example/", 3); got = await r.value
        that(got == "finished" && Actor_.said.contains { $0.1.contains("the page went from game.example to ads.example") }, "an ad doesn't stop it: \(got)")
        // The user clicks something on the page itself, or closes some other tab
        a = fresh(.fast) { _, n in n < 4 ? "wait 0.2\nsee" : "done finished" }; r = result(a, "keep going"); await pause(200); Hands.touched = Date(); now = page("https://game.example/play", 1); got = await r.value
        that(got == "finished", "touching the page isn't leaving it: \(got)")

        // A correction gets through during a long wait, and is kept for a model that takes over
        a = fresh(.fast) { _, n in n == 1 ? "wait 60\nclick 1" : "done ok" }; r = result(a, "keep going"); await pause(400); t = Date(); a.steer("use rare words", also: "use rear words"); got = await r.value
        that(got == "ok" && Date().timeIntervalSince(t) < 0.8 && Actor_.said.last!.1.contains("the user just added: use rare words (another listener heard: “use rear words”)"), "correction: \(got) after \(Date().timeIntervalSince(t)) s")
        // While the user speaks the hands stay still
        a = fresh(.fast) { _, n in n == 1 ? "wait 0.1\nwait 0.1\nwait 0.1" : "done ok" }; t = Date(); r = result(a, "keep going"); a.quiet(); await pause(300); a.quiet(); got = await r.value
        that(got == "ok" && Date().timeIntervalSince(t) > 1.1, "it holds still while the user speaks: \(Date().timeIntervalSince(t)) s")

        // Two models
        a = fresh(.auto) { s, _ in s == .fast ? "strong" : "done by the strong one" }; got = await result(a, "sort out this mess").value
        that(got == "by the strong one" && Actor_.said.map(\.0) == [.fast, .careful] && Actor_.said[1].1.contains("a faster model started on this"), "the fast one hands over: \(got) \(Actor_.said.map(\.0))")
        a = fresh(.auto) { s, _ in "done \(s)" }; got = await result(a, "win this game").value; that(got == "careful" && Actor_.said.count == 1, "hard from the start: \(got)")
        a = fresh(.auto) { s, _ in "done \(s)" }; got = await result(a, "press the blue button").value; that(got == "fast", "easy stays fast: \(got)")
        a = fresh(.auto) { s, _ in s == .fast ? "click 99" : "done fixed" }; got = await result(a, "press the blue button").value; that(got == "fixed" && Actor_.said.filter { $0.0 == .fast }.count == 3, "stuck, so the strong one takes over: \(got)")
        a = fresh(.fast) { _, n in n == 1 ? "strong" : "done alone" }; got = await result(a, "x").value; that(got == "alone" && Actor_.said.allSatisfy { $0.0 == .fast }, "only Auto changes models: \(got)")

        // The first half of a sentence
        a = fresh(.auto) { _, n in n == 1 ? "scroll down\nclick 1\ntype hello\nsee" : "done all of it" }; a.headStart("go to my profile and open"); await pause(400)
        got = await result(a, "go to my profile and open the first one").value
        that(got == "all of it" && Actor_.said[0].1.contains("still speaking") && Actor_.said[1].1.contains("goal: go to my profile and open the first one"), "head start: \(got)")
        that(!Actor_.said[1].1.contains("click 1") && !Actor_.said[1].1.contains("type hello"), "a head start never clicks or types")
        a = fresh(.auto) { _, _ in "done asked" }; a.early("wait 0.1"); got = await result(a, "open it", known: "Opened it.").value
        that(got == "Opened it." && Actor_.said.isEmpty, "nothing left to ask Claude: \(got)")
        a = fresh(.auto) { _, _ in "done asked" }; a.early("click 99"); got = await result(a, "open it", known: "Opened it.").value
        that(got == "asked", "an early step that failed goes to Claude: \(got)")

        Screen.pretend = nil; Hands.testing = false; Claude.stand = nil; Hands.touched = nil
    }
}
