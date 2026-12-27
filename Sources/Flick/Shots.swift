import AppKit
import ScreenCaptureKit
import SwiftUI

/// Pictures for the README and for looking at the design. Everything in them is made up, everything drawn is the real thing.
extension Check {
    /// Photographs the whole setup with made-up states. Silent, and nothing is asked for, saved or changed.
    static func tour(_ folder: String, _ only: [String]) async {
        Claude.prefs = UserDefaults(suiteName: "flick.test")!; Claude.prefs.set(true, forKey: "muted"); Claude.prefs.removeObject(forKey: "way")
        let c = Checks(); c.pretend = true; c.asked = true
        let g = Guide(c)
        let w = TourView.window(g, NSPanel.self, .nonactivatingPanel)
        w.level = .floating; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        g.open(.hello); w.orderFrontRegardless()
        func snap(_ n: String, _ ms: Int = 1700) async {
            if !only.isEmpty, !only.contains(where: { n.contains($0) }) { return }
            await wait(ms)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(w.windowNumber)", "\(folder)/\(n).png"]
            try? p.run(); p.waitUntilExit()
        }
        await snap("00-coal", 500); await snap("01-spark", 700); await snap("02-hello", 3600)
        c.installed = false; g.next(); await snap("03-claude-missing")
        c.installed = true; g.settle(); await snap("04-claude-signin", 400)
        c.way = .key; await snap("05-key", 500); c.trouble = "Claude didn't accept this API key."; await snap("06-key-wrong", 300)
        c.way = .plan; c.trouble = ""; c.plan = "max"; g.settle(); await snap("07-claude-ok", 500)
        g.next(); await snap("08-voice"); c.got = 212_000_000; c.pace = 18_000_000; await snap("09-voice-loading", 900)
        c.got = nil; c.model = true; g.settle(); await snap("10-voice-ok", 900)
        g.next(); await snap("11-mic"); g.meter.fake = 0.75; c.mic = true; g.settle(); await snap("12-mic-ok", 900)
        g.next(); await snap("13-hands"); c.access = true; g.settle(); await snap("14-hands-ok", 900)
        g.next(); await snap("15-call"); g.down = true; g.felt = true; g.always = true; g.settle(); await snap("16-call-pressed", 700); g.down = false
        g.next(); await snap("17-try"); g.tried = true; await snap("18-done", 1500)
        g.go(.all); g.tour = false; g.settle(); await snap("19-all"); g.go(.voice); await snap("20-one"); c.mic = false; c.plan = nil; g.go(.all); await snap("21-missing")
        g.close(); w.orderOut(nil)
        UserDefaults.standard.removePersistentDomain(forName: "flick.test")
    }

    /// Records the setup from a cold ember to done, as numbered pictures with their time in the name.
    static func film(_ folder: String) async {
        Claude.prefs = UserDefaults(suiteName: "flick.test")!; Claude.prefs.set(true, forKey: "muted")
        let c = Checks(); c.pretend = true; c.asked = true
        let g = Guide(c), w = TourView.window(g, NSPanel.self, .nonactivatingPanel)
        w.level = .floating; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        g.meter.fake = 0; g.open(.hello); w.orderFrontRegardless(); await wait(60)
        guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let me = all.windows.first(where: { Int($0.windowID) == w.windowNumber }) else { return print("no picture") }
        let f = SCContentFilter(desktopIndependentWindow: me), k = SCStreamConfiguration(); k.width = 1200; k.height = 800; k.showsCursor = false; k.ignoreShadowsSingleWindow = true
        let start = Date()
        let reel = Task.detached {
            while !Task.isCancelled {
                let t = Date()
                if let i = try? await SCScreenshotManager.captureImage(contentFilter: f, configuration: k) {
                    let ms = Int(t.timeIntervalSince(start) * 1000)
                    try? NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.96])?.write(to: URL(fileURLWithPath: "\(folder)/\(String(format: "%05d", ms)).jpg"))
                }
                try? await Task.sleep(for: .seconds(max(0, 0.062 - Date().timeIntervalSince(t))))
            }
        }
        await wait(4600)
        g.next(); await wait(900); c.plan = "max"; g.settle(); await wait(1300)
        g.next(); await wait(500); c.pace = 60_000_000
        for i in 0...22 { c.got = Int64(Voice.bytes) * Int64(i) / 22; await wait(60) }
        c.got = nil; c.model = true; g.settle(); await wait(1000)
        g.next(); await wait(300); c.mic = true; g.settle(); for i in 0..<24 { g.meter.fake = 0.45 + 0.45 * sin(Float(i) * 0.9); await wait(65) }
        g.next(); await wait(900); c.access = true; g.settle(); await wait(900)
        g.next(); await wait(700); g.down = true; g.felt = true; g.settle(); await wait(500); g.down = false; await wait(500)
        g.next(); await wait(1100); g.tried = true; await wait(2300)
        reel.cancel(); await wait(150); g.close(); w.orderOut(nil)
        UserDefaults.standard.removePersistentDomain(forName: "flick.test")
    }

    /// Lets Flick label, highlight, box and write on a sample window.
    static func demo(_ folder: String) async {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Invoices"; w.titlebarAppearsTransparent = true; w.level = .floating; w.appearance = NSAppearance(named: .aqua)
        w.contentView = NSHostingView(rootView: Sample()); w.setContentSize(NSSize(width: 640, height: 400)); w.center(); w.orderFrontRegardless()
        let me = NSRunningApplication.current
        Screen.wake(me); await wait(1200)
        let s = await Task.detached { Screen.read(me) }.value
        func id(_ l: String) -> Int { (s.items.firstIndex { $0.label.contains(l) || $0.value.contains(l) } ?? -1) + 1 }
        func run(_ line: String) {
            do {
                switch Act(line) {
                case .mark(let k, let p, let x)?: try Ink.shared.mark(k, p, x, in: s, view: { CGPoint(x: s.frame.minX + $0.x, y: s.frame.minY + $0.y) }, scale: 1)
                case .write(let at, let x)?: Ink.shared.write(x, at, near: s.frame)
                default: print("not understood:", line)
                }
            } catch { print(line, "failed:", (error as? Miss)?.why ?? "\(error)") }
        }
        let back = CGColor(srgbRed: 0.953, green: 0.910, blue: 0.875, alpha: 1), m = Model(), pill = PillPanel(PillView(m: m) {})
        for (name, said, lines) in [
            ("label", "Label these buttons for me", ["label \(id("Remind")) Emails Alex again", "label \(id("Export")) Saves it as a PDF", "label \(id("Archive")) Hides it, deletes nothing"]),
            ("highlight", "Highlight how much it is and when it’s due", ["highlight \(id("is due on")) \"1,240 euros\" What they owe you", "highlight \(id("is due on")) \"14 January\" In 17 days"]),
            ("box", "Where do I change the bank account?", ["box \(id("Bank account")) Click here to change it"]),
            ("note", "Sum this up and leave me a note", [#"write right **Invoice 2041**\nAlex owes you 1,240 euros by 14 January.\n- Two reminders are already out\n- The bank account is your old one"#]),
        ] {
            // Notes sit at the edge of the screen, so the window goes there too.
            if name == "note", let v = NSScreen.main?.visibleFrame { w.setFrameOrigin(NSPoint(x: v.maxX - 960, y: w.frame.minY)); await wait(300) }
            for l in lines { run(l) }
            await wait(700); await photo("\(folder)/\(name).png", w, on: back)
            let r = Ink.flip(w.frame), o = NSScreen.screens.first { $0.frame.intersects(w.frame) }.map { Ink.flip($0.frame) } ?? .zero
            print(name, Int(r.minX - o.minX), Int(r.minY - o.minY), Int(r.width), Int(r.height))
            Ink.shared.clear(); await wait(350)
            // What was said, in the real pill
            m.levels = [0.3, 0.8, 0.5, 1, 0.4]; m.text = said; m.phase = .listening; pill.show(typing: false); await wait(450)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(pill.windowNumber)", "\(folder)/said-\(name).png"]
            try? p.run(); p.waitUntilExit(); pill.orderOut(nil)
        }
        w.orderOut(nil)
    }

    private struct Sample: View {
        var body: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(["Invoice 2041", "Invoice 2040", "Invoice 2039", "Invoice 2038"], id: \.self) { n in
                        Text(n).font(.system(size: 13, weight: n.hasSuffix("41") ? .semibold : .regular)).padding(.horizontal, 10).frame(width: 150, height: 30, alignment: .leading)
                            .background(n.hasSuffix("41") ? AnyShapeStyle(.black.opacity(0.08)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
                    }
                    Spacer()
                }.padding(.top, 48).padding(.horizontal, 12).frame(maxHeight: .infinity).background(Color(white: 0.945))
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) { Spacer(); ForEach([("Remind", "bell"), ("Export", "square.and.arrow.up"), ("Archive", "archivebox")], id: \.0) { n, i in Button {} label: { Label(n, systemImage: i).labelStyle(.iconOnly).frame(width: 26, height: 18) }.accessibilityLabel(n) } }.padding(.top, 12)
                    Text("Invoice 2041").font(.system(size: 26, weight: .semibold))
                    Text("The total of 1,240 euros is due on 14 January.").font(.system(size: 15))
                    VStack(spacing: 0) {
                        ForEach([("Client", "Alex Moreno"), ("Sent", "1 December"), ("Reminders", "2")], id: \.0) { a, b in HStack { Text(a).foregroundStyle(.secondary); Spacer(); Text(b) }.frame(height: 32); Divider() }
                        Button {} label: { HStack { Text("Bank account").foregroundStyle(.secondary); Spacer(); Text("ending in 04"); Image(systemName: "chevron.right").font(.system(size: 10)) }.frame(height: 32).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Bank account")
                    }.font(.system(size: 13))
                    Spacer()
                }.padding(.horizontal, 26).background(.white)
            }.ignoresSafeArea().foregroundStyle(.black)
        }
    }
}
