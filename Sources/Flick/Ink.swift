import AppKit
import SwiftUI

/// What Flick draws for the user: boxes, highlights, labels and notes, anywhere on any screen.
/// Clicks go straight through the drawings. They follow what they point at, hide when it is covered, and go when it goes.
@MainActor @Observable
final class Ink {
    static let shared = Ink()

    enum Kind: String { case box, highlight, label }

    /// Where a note goes.
    enum Side: Equatable {
        case spot(x: Int, y: Int)   // -1 left or top, 0 middle, 1 right or bottom
        case at(CGPoint)            // on a picture

        /// "top-right Hello" gives the place and "Hello". Without a place it goes top right.
        static func cut(_ s: String) -> (Side, String) {
            if let m = s.firstMatch(of: #/^(\d+)\s*,\s*(\d+)\s+(.+)$/#), let x = Double(m.1), let y = Double(m.2) { return (.at(CGPoint(x: x, y: y)), String(m.3)) }
            guard let m = s.firstMatch(of: #/^(top|bottom|left|right|center|centre|middle)(?:[ -](left|right|center|centre|middle))?\b[:,]?\s*(.*)$/#.ignoresCase()) else { return (.spot(x: 1, y: -1), s) }
            let all = [m.1.lowercased(), m.2?.lowercased() ?? ""]
            return (.spot(x: all.contains("left") ? -1 : all.contains("right") ? 1 : 0, y: all.contains("top") ? -1 : all.contains("bottom") ? 1 : 0), String(m.3))
        }
    }

    /// What a drawing holds on to.
    enum Anchor {
        case things([AXUIElement], words: String?, inside: AXUIElement?)
        case window(CGWindowID, CGPoint)
        case fixed
    }

    struct Mark: Identifiable {
        let id: Int
        let kind: Kind
        let text: String
        let name: String
        let pid: pid_t
        let anchor: Anchor
        var rect: CGRect   // counts from the top left, like Accessibility does
        /// Where the label sits, counted from the corner of `rect`.
        var tag = CGRect.null
        var shown = true
        var lost = 0
    }

    private(set) var marks: [Mark] = []
    @ObservationIgnored private(set) var notes: [NotePanel] = []
    @ObservationIgnored private var sheets: [NSPanel] = []
    @ObservationIgnored private var next = 0
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var escape: Any?
    @ObservationIgnored private var screens: Any?

    var empty: Bool { marks.isEmpty && notes.isEmpty }

    /// What Claude is told about its own drawings.
    var text: String {
        guard !empty else { return "" }
        let all = marks.map { "\($0.kind.rawValue) on \($0.name)" + ($0.text.isEmpty ? "" : " “\($0.text)”") } + notes.map { "note “\($0.words.prefix(200))”" }
        return "drawn by you, still on the screen: " + all.joined(separator: " | ").replacingOccurrences(of: "\n", with: " ") + "\n"
    }

    /// "Clear the screen" needs no model, as long as there is something to clear.
    static func clears(_ goal: String) -> Bool {
        Gate.match(Gate.plain(goal), #"^(please )?(clear|wipe)( (the |my )?screen| everything| all| it| that| (the |your |those |these |all )*(labels?|boxes|box|marks?|highlights?|drawings?|notes?))?( please)?$|^(please )?(remove|hide) (the |your |those |these |all )*(labels?|boxes|box|marks?|highlights?|drawings?)( please)?$"#)
    }

    // MARK: Drawing

    /// `view` turns a point on the last picture into a point on the screen.
    func mark(_ kind: Kind, _ place: Act.Place, _ text: String, in s: Snapshot?, view: (CGPoint) -> CGPoint, scale: CGFloat) throws {
        if kind == .label, text.isEmpty { throw Miss("a label needs words") }
        guard marks.count < 60 else { throw Miss("that is too much on the screen, `clear` first") }
        var name = "a spot", pid = s?.pid ?? 0
        let anchor: Anchor, rect: CGRect
        switch place {
        case .ids(let ids, let words):
            guard let s else { throw Miss("no app is in front") }
            guard let some = Optional(ids.compactMap { s[$0] }), let first = some.first else { throw Miss("there is no \(ids.lowerBound) in the latest window") }
            var said = words
            if let w = words, first.el.frame(of: w) == nil {
                if !first.label.localizedCaseInsensitiveContains(w), !first.value.localizedCaseInsensitiveContains(w) { throw Miss("“\(w)” is not in \(ids.lowerBound)") }
                said = nil // The app can't say where in the text it is, so mark all of it.
            }
            some.forEach { AXUIElementSetMessagingTimeout($0.el, 0.3) }
            anchor = .things(some.map(\.el), words: said, inside: first.el.scroller())
            name = String((words ?? (first.label.isEmpty ? first.role : first.label)).prefix(40))
            let probe = Mark(id: 0, kind: kind, text: "", name: "", pid: pid, anchor: anchor, rect: .zero)
            guard let r = Ink.find(probe, Ink.windows())?.rect, r.width > 1, r.height > 1 else { throw Miss("\(ids.lowerBound) is not visible right now") }
            rect = r
        case .area(let a):
            let o = view(a.origin)
            rect = CGRect(x: o.x, y: o.y, width: a.width / scale, height: a.height / scale)
            let mid = CGPoint(x: rect.midX, y: rect.midY)
            guard NSScreen.screens.contains(where: { Ink.flip($0.frame).contains(mid) }) else { throw Miss("that is not on the screen") }
            if let w = Ink.top(mid, Ink.windows()) { pid = w.pid; anchor = .window(w.id, CGPoint(x: rect.minX - w.bounds.minX, y: rect.minY - w.bounds.minY)) } else { anchor = .fixed }
        }
        next += 1
        marks.append(Mark(id: next, kind: kind, text: text, name: name, pid: pid, anchor: anchor, rect: rect))
        _ = Pointer.shared.glide(to: CGPoint(x: rect.minX, y: rect.maxY))
        arrange(around: s?.items ?? [])
        settle(); update(); follow()
    }

    /// Gives every label its place. Afterwards it moves with its thing and doesn't jump around.
    private func arrange(around items: [Item]) {
        for f in NSScreen.screens.map({ Ink.flip($0.frame) }) {
            let mine = marks.indices.filter { marks[$0].shown && f.contains(CGPoint(x: marks[$0].rect.midX, y: marks[$0].rect.midY)) }
            guard !mine.isEmpty else { continue }
            // Other controls nearby. Big ones hold things rather than being one, and can't be avoided anyway.
            let near = items.map(\.frame).filter { $0.width < 420 && $0.height < 90 && $0.intersects(f) }
            let got = Ink.lay(mine.map { (marks[$0].rect, Tag.size(marks[$0].text), marks[$0].kind == .label) }, in: f, avoiding: near)
            for (i, g) in zip(mine, got) where !g.isNull { marks[i].tag = g.offsetBy(dx: -marks[i].rect.minX, dy: -marks[i].rect.minY) }
        }
    }

    func write(_ text: String, _ side: Side = .spot(x: 1, y: -1), near: CGRect? = nil) {
        if notes.count >= 8 { notes.removeFirst().orderOut(nil) }
        let n = NotePanel(String(text.prefix(1400)), side)
        n.onClose = { [weak self, weak n] in guard let self, let n else { return }; notes.removeAll { $0 === n }; n.orderOut(nil); update() }
        let mid = near.map { CGPoint(x: $0.midX, y: $0.midY) } ?? Ink.flip(NSEvent.mouseLocation)
        n.on = (NSScreen.screens.first { Ink.flip($0.frame).contains(mid) } ?? NSScreen.main)?.visibleFrame ?? .zero
        put(n)
        notes.append(n)
        n.orderFrontRegardless()
        update()
        NSAccessibility.post(element: n, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Claude sometimes breaks a note over several lines.
    func more(_ text: String) {
        guard let n = notes.last else { return }
        n.words = String((n.words + "\n" + text).prefix(1400)); put(n)
    }

    func clear() {
        marks = []
        notes.forEach { $0.orderOut(nil) }; notes = []
        update()
    }

    // MARK: Notes

    /// Puts a note where it was asked for, below or above others there. If it would cover a drawing, it takes another side.
    private func put(_ n: NotePanel) {
        let size = n.card.size, v = n.on
        let others = notes.filter { $0 !== n }.map(\.card)
        let drawn = marks.filter(\.shown).map { Ink.flip($0.rect).insetBy(dx: -10, dy: -10) }
        if case .at(let p) = n.side {
            let q = Ink.flip(p)
            n.place(NSPoint(x: min(max(q.x, v.minX + 12), v.maxX - size.width - 12), y: min(max(q.y - size.height, v.minY + 12), v.maxY - size.height - 12)))
            return
        }
        guard case .spot(let x, let y) = n.side else { return }
        var first: NSPoint?
        for (x, y) in [(x, y), (1, -1), (1, 1), (-1, -1), (-1, 1), (1, 0), (-1, 0), (0, -1)] {
            var r = NSRect(origin: .zero, size: size)
            r.origin.x = x < 0 ? v.minX + 20 : x > 0 ? v.maxX - 20 - size.width : v.midX - size.width / 2
            // The pill lives at the bottom middle.
            r.origin.y = y < 0 ? v.maxY - 20 - size.height : y > 0 ? v.minY + (x == 0 ? 120 : 20) : v.midY - size.height / 2
            while let o = others.first(where: { $0.insetBy(dx: -5, dy: -5).intersects(r) }) { r.origin.y = y > 0 ? o.maxY + 10 : o.minY - 10 - size.height }
            if first == nil { first = r.origin }
            if v.contains(r), !drawn.contains(where: { $0.intersects(r) }) { n.place(r.origin); return }
        }
        n.place(first ?? v.origin)
    }

    /// A new drawing may be under a note that was there first. Notes the user has moved stay where they are.
    private func settle() {
        let drawn = marks.filter(\.shown).map { Ink.flip($0.rect) }
        for n in notes where !n.moved && drawn.contains(where: { $0.intersects(n.card) }) { put(n) }
    }

    // MARK: Following

    struct Window { let id: CGWindowID, pid: pid_t, bounds: CGRect }

    /// Windows on the screen, front to back. Menus, the Dock and Flick's own drawings are left out.
    nonisolated static func windows() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard let l = w["kCGWindowLayer"] as? Int, l >= 0, l < 20, w["kCGWindowAlpha"] as? Double ?? 1 > 0.05,
                  let id = w["kCGWindowNumber"] as? UInt32, let pid = w["kCGWindowOwnerPID"] as? Int32,
                  let b = w["kCGWindowBounds"] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return Window(id: id, pid: pid, bounds: r)
        }
    }

    nonisolated static func top(_ p: CGPoint, _ all: [Window]) -> Window? {
        all.first { $0.bounds.contains(p) && ($0.pid == getpid() || NSRunningApplication(processIdentifier: $0.pid)?.activationPolicy == .regular) }
    }

    /// Where a drawing belongs now. Nil when what it points at is gone.
    nonisolated static func find(_ m: Mark, _ all: [Window]) -> (rect: CGRect, shown: Bool)? {
        switch m.anchor {
        case .fixed: return (m.rect, true)
        case .window(let id, let off):
            guard let w = all.first(where: { $0.id == id }) else {
                return (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [Any])?.isEmpty == false ? (m.rect, false) : nil
            }
            let r = CGRect(origin: CGPoint(x: w.bounds.minX + off.x, y: w.bounds.minY + off.y), size: m.rect.size)
            return (r, top(CGPoint(x: r.midX, y: r.midY), all)?.id == id)
        case .things(let els, let words, let inside):
            let some = els.compactMap { e in words.flatMap { e.frame(of: $0) } ?? e.frame }.filter { $0.width > 0 && $0.height > 0 }
            guard var r = some.first else { return nil }
            some.dropFirst().forEach { r = r.union($0) }
            if let f = inside?.frame { r = r.intersection(f) }
            guard !r.isNull, r.width > 2, r.height > 2 else { return (m.rect, false) }
            return (r, top(CGPoint(x: r.midX, y: r.midY), all)?.pid == m.pid)
        }
    }

    private func follow() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while let self, !Task.isCancelled, !marks.isEmpty {
                let was = marks
                let now = await Task.detached(priority: .userInitiated) { let all = Ink.windows(); return was.map { Ink.find($0, all) } }.value
                var moving = false
                for (m, f) in zip(was, now) {
                    guard let i = marks.firstIndex(where: { $0.id == m.id }) else { continue }
                    guard let f else {
                        // One miss can be a busy app. Several in a row mean it is gone.
                        if marks[i].lost > 4 { marks.remove(at: i) } else { marks[i].lost += 1; if marks[i].shown { marks[i].shown = false } }
                        continue
                    }
                    if marks[i].lost > 0 { marks[i].lost = 0 }
                    if marks[i].rect != f.rect { marks[i].rect = f.rect; moving = true }
                    if marks[i].shown != f.shown { marks[i].shown = f.shown }
                }
                if marks.count != was.count { update() }
                try? await Task.sleep(for: .milliseconds(moving ? 14 : marks.contains(where: \.shown) ? 90 : 250))
            }
            self?.loop = nil
        }
    }

    // MARK: Windows

    private func update() {
        if marks.isEmpty { sheets.forEach { $0.orderOut(nil) }; sheets = [] } else if sheets.isEmpty { spread() }
        if empty {
            if let escape { NSEvent.removeMonitor(escape) }
            escape = nil
        } else if escape == nil {
            // Only watches for the escape key, and the app in front still gets it.
            escape = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in if e.keyCode == 53 { MainActor.assumeIsolated { Ink.shared.clear() } } }
        }
        if screens == nil {
            screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { let me = Ink.shared; me.sheets.forEach { $0.orderOut(nil) }; me.sheets = []; if !me.marks.isEmpty { me.spread() } }
            }
        }
    }

    /// One clear sheet over each screen.
    private func spread() {
        sheets = NSScreen.screens.map { s in
            let p = NSPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            p.level = Ink.level; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let v = NSHostingView(rootView: InkView(ink: self, screen: Ink.flip(s.frame)))
            v.safeAreaRegions = []
            p.contentView = v
            p.setFrame(s.frame, display: false)
            p.orderFrontRegardless()
            return p
        }
    }

    static let level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)

    /// Between the two ways macOS counts: from the top left and from the bottom left.
    static func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height) }
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y) }

    /// Notes can be dragged and closed with the mouse, but never catch a click that Flick makes itself.
    nonisolated static func through(_ on: Bool) {
        let work = { MainActor.assumeIsolated { shared.notes.forEach { $0.ignoresMouseEvents = on } } }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
    }

    // MARK: Label places

    /// Beside its thing, on the screen, and off everything else that is marked. `side` prefers left and right.
    nonisolated static func lay(_ all: [(rect: CGRect, tag: CGSize, side: Bool)], in screen: CGRect, avoiding near: [CGRect] = []) -> [CGRect] {
        var taken = all.map(\.rect), out: [CGRect] = []
        let room = screen.insetBy(dx: 8, dy: 8)
        for t in all {
            guard t.tag.width > 0 else { out.append(.null); continue }
            let r = t.rect, w = t.tag.width, h = t.tag.height
            var best = CGRect.zero, least = CGFloat.infinity
            func consider(_ x: CGFloat, _ y: CGFloat, _ cost: CGFloat, own: Bool = true) {
                let c = CGRect(x: min(max(x, room.minX), max(room.minX, room.maxX - w)), y: min(max(y, room.minY), max(room.minY, room.maxY - h)), width: w, height: h)
                var sum = cost
                for o in taken where own || o != r { let i = o.intersection(c); if !i.isNull { sum += i.width * i.height } }
                // Covering an unmarked control is allowed when the only other way is far from its thing.
                for o in near where !o.intersects(r) { let i = o.intersection(c); if !i.isNull { sum += min(30, i.width * i.height * 0.05) } }
                if sum < least { least = sum; best = c }
            }
            for k in 0..<5 {
                let up = 9 + CGFloat(k) * (h + 6), out = 18 + CGFloat(k) * 26, step = CGFloat(k) * 12
                let beside = [(r.maxX + out, r.midY - h / 2), (r.minX - out - w, r.midY - h / 2)]
                let around = [(r.minX - 4, r.minY - up - h), (r.minX - 4, r.maxY + up), (r.maxX + 4 - w, r.minY - up - h), (r.maxX + 4 - w, r.maxY + up)]
                for (n, p) in (t.side ? beside + around : around + beside).enumerated() { consider(p.0, p.1, step + CGFloat(n)) }
                if least < step + 6 { break }
            }
            // Something as big as the window has no room around it, so the label goes inside.
            consider(r.minX + 10, r.minY + 10, 60, own: false)
            taken.append(best); out.append(best)
        }
        return out
    }
}

// MARK: - Views

private struct InkView: View {
    let ink: Ink
    let screen: CGRect
    var body: some View {
        let mine = ink.marks.filter { $0.shown && screen.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        ZStack(alignment: .topLeading) {
            ForEach(mine) { m in
                let r = m.rect.offsetBy(dx: -screen.minX, dy: -screen.minY)
                Drawn(m: m, tag: m.tag.isNull ? nil : kept(m.tag.offsetBy(dx: r.minX, dy: r.minY)), rect: r)
            }
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }
    /// A label never leaves the screen, even when its window is pushed over the edge.
    private func kept(_ t: CGRect) -> CGRect {
        CGRect(x: min(max(8, t.minX), max(8, screen.width - 8 - t.width)), y: min(max(8, t.minY), max(8, screen.height - 8 - t.height)), width: t.width, height: t.height)
    }
}

private struct Drawn: View {
    let m: Ink.Mark
    let tag: CGRect?
    let rect: CGRect
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch m.kind {
            case .box:
                let r = rect.insetBy(dx: -5, dy: -5), s = RoundedRectangle(cornerRadius: min(9, r.height / 3), style: .continuous)
                ZStack {
                    s.stroke(.black.opacity(0.35), lineWidth: 5).blur(radius: 1.5).opacity(on ? 1 : 0)
                    s.trim(from: 0, to: on ? 1 : 0).stroke(Look.ember, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }.frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            case .highlight:
                let r = rect.insetBy(dx: -3, dy: -2), s = RoundedRectangle(cornerRadius: 5, style: .continuous)
                s.fill(Look.ember.opacity(0.3)).overlay(s.strokeBorder(Look.ember.opacity(0.75), lineWidth: 1))
                    .frame(width: r.width, height: r.height).scaleEffect(x: on ? 1 : 0, anchor: .leading).offset(x: r.minX, y: r.minY)
            case .label: EmptyView()
            }
            if let tag {
                let edge = m.kind == .label ? rect : rect.insetBy(dx: -5, dy: -5), a = near(edge, tag), b = near(tag, edge)
                if m.kind == .label || hypot(a.x - b.x, a.y - b.y) > 14 {
                    Path { $0.move(to: a); $0.addLine(to: b) }.stroke(Look.ember, lineWidth: 2).shadow(color: .black.opacity(0.4), radius: 1.5).opacity(on ? 1 : 0)
                    if m.kind == .label { Circle().fill(Look.ember).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).frame(width: 9, height: 9).offset(x: a.x - 4.5, y: a.y - 4.5).opacity(on ? 1 : 0) }
                }
                Tag(text: m.text).frame(width: tag.width, height: tag.height).offset(x: tag.minX, y: tag.minY).opacity(on ? 1 : 0)
            }
        }
        .onAppear { if still { on = true } else { withAnimation(.easeOut(duration: 0.26)) { on = true } } }
    }

    /// The point of `r` closest to the middle of `o`, kept on its edge.
    private func near(_ r: CGRect, _ o: CGRect) -> CGPoint {
        let x = max(r.minX, o.minX), X = min(r.maxX, o.maxX), y = max(r.minY, o.minY), Y = min(r.maxY, o.maxY)
        return CGPoint(x: x <= X ? (x + X) / 2 : o.minX > r.maxX ? r.maxX : r.minX, y: y <= Y ? (y + Y) / 2 : o.minY > r.maxY ? r.maxY : r.minY)
    }
}

private struct Tag: View {
    let text: String
    static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    static func size(_ t: String) -> CGSize {
        guard !t.isEmpty else { return .zero }
        let r = (t as NSString).boundingRect(with: CGSize(width: 280, height: 400), options: [.usesLineFragmentOrigin], attributes: [.font: font])
        return CGSize(width: ceil(r.width) + 24, height: ceil(r.height) + 13)
    }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Look.base, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}

/// A note on the screen. Drag it anywhere, or close it with its ×.
final class NotePanel: NSPanel {
    let side: Ink.Side
    var words: String { didSet { fill() } }
    /// The part of the screen it may use.
    var on = NSRect.zero
    var onClose: () -> Void = {}
    private var home = NSPoint.zero
    static let edge: CGFloat = 22
    override var canBecomeKey: Bool { false }

    var card: NSRect { frame.insetBy(dx: NotePanel.edge, dy: NotePanel.edge) }
    var moved: Bool { abs(frame.minX - home.x) + abs(frame.minY - home.y) > 2 }

    init(_ t: String, _ s: Ink.Side) {
        words = t; side = s
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = Ink.level; hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        fill()
    }

    /// `p` is where the bottom left of the visible card goes.
    func place(_ p: NSPoint) { home = NSPoint(x: p.x - NotePanel.edge, y: p.y - NotePanel.edge); setFrameOrigin(home) }

    private func fill() {
        let v = FirstClick(rootView: NoteView(text: words) { [weak self] in self?.onClose() })
        contentView = v
        setContentSize(v.fittingSize)
    }

    /// The first click counts, even though a note is never the active window.
    private final class FirstClick<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true } }
}

private struct NoteView: View {
    let text: String
    let close: () -> Void
    @State private var over = false

    /// **Bold** works. Links are only text here, so nothing on a note can be opened by accident.
    private var words: AttributedString {
        let t = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.hasPrefix("- ") || $0.hasPrefix("* ") ? "•  " + $0.dropFirst(2) : String($0) }.joined(separator: "\n")
        var a = (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
        for r in a.runs where r.link != nil { a[r.range].link = nil }
        return a
    }

    /// As wide as its longest line, up to a limit. Measured in bold, which is never narrower.
    private var width: CGFloat {
        let t = String(words.characters) as NSString
        return min(300, ceil(t.boundingRect(with: CGSize(width: 4000, height: 4000), options: [.usesLineFragmentOrigin], attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold)]).width) + 2)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: Look.mark).resizable().interpolation(.high).antialiased(true).scaledToFit().frame(width: 17, height: 17).accessibilityHidden(true)
            Text(words).font(.system(size: 14)).lineSpacing(2.5).lineLimit(26)
                .frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(over ? 0.85 : 0.35)).frame(width: 20, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Close note")
        }
        .padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 13)
        .foregroundStyle(.white)
        .background(Look.base, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.13)))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
        .onHover { over = $0 }
        .shadow(color: .black.opacity(0.35), radius: 13, y: 5)
        .padding(NotePanel.edge)
        .environment(\.colorScheme, .dark)
    }
}

extension AXUIElement {
    /// Where some words are inside a longer text, if the app can tell.
    func frame(of words: String) -> CGRect? {
        guard let t = string("AXValue") ?? string("AXTitle"), let r = t.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let n = NSRange(r, in: t)
        var c = CFRange(location: n.location, length: n.length), out: CFTypeRef?
        guard let v = AXValueCreate(.cfRange, &c), AXUIElementCopyParameterizedAttributeValue(self, "AXBoundsForRange" as CFString, v, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var b = CGRect.zero
        guard AXValueGetValue(out as! AXValue, .cgRect, &b), b.width > 1, b.height > 1 else { return nil }
        return b
    }

    /// The part of the window that scrolls it, so a drawing disappears when its thing scrolls out of sight.
    func scroller() -> AXUIElement? {
        var at = element("AXParent")
        for _ in 0..<50 {
            guard let e = at else { return nil }
            let r = e.string("AXRole")
            if r == "AXScrollArea" { return e }
            if r == "AXWindow" { return e }
            at = e.element("AXParent")
        }
        return nil
    }
}
