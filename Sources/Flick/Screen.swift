import AppKit
import ApplicationServices
import ScreenCaptureKit

/// One control on screen. `id` is what Claude uses to point at it.
struct Item {
    let el: AXUIElement
    let role: String
    var label: String
    let value: String
    let marks: String
    let frame: CGRect
    var isText: Bool { role == "text" || role == "heading" }
}

/// The front window, read as text. Reading takes milliseconds; a screenshot costs seconds of model time.
struct Snapshot {
    let app: NSRunningApplication
    let window: AXUIElement?
    let frame: CGRect
    let items: [Item]
    let text: String
    var url = ""
    let busy: Bool
    let ms: Int

    var at = Date()

    var pid: pid_t { app.processIdentifier }
    var tabs: Int { items.lazy.filter { $0.role == "tab" }.count }
    /// The page this was is no longer in front: closed, or another tab was chosen.
    func gone(_ now: Snapshot) -> Bool {
        guard !url.isEmpty, pid == now.pid else { return false }
        return Agent.host(url) != Agent.host(now.url) || (now.tabs < tabs && url != now.url)
    }
    subscript(id: Int) -> Item? { id >= 1 && id <= items.count ? items[id - 1] : nil }
    func contains(_ s: String) -> Bool { text.range(of: s, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
}

enum Screen {
    /// The tests put their own window here.
    static var pretend: (() -> Snapshot)?
    /// FLICK_FRONT is an app's process number. Tests work on that app wherever it is, and leave the user's screen alone.
    static let test = ProcessInfo.processInfo.environment["FLICK_FRONT"].flatMap(Int32.init).flatMap(NSRunningApplication.init)
    static func front() -> NSRunningApplication? {
        if let test { return test }
        if pretend != nil { return .current }
        let me = ProcessInfo.processInfo.processIdentifier
        if let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != me { return a }
        return NSWorkspace.shared.menuBarOwningApplication
    }

    /// Chromium and Electron build their accessibility tree only when asked.
    static func wake(_ app: NSRunningApplication) {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.3)
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let u = app.bundleURL?.standardizedFileURL, browsers.contains(u) {
            AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    static let browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).map(\.standardizedFileURL))

    static func read(_ app: NSRunningApplication) -> Snapshot {
        if let pretend { return pretend() }
        var r = Reader(app: app)
        return r.read()
    }

    /// Reads until the window stops changing, so Claude never has to guess a delay.
    static func settled(after old: Snapshot?, limit: Double = 1.2) async -> Snapshot? {
        let start = Date()
        guard var app = Hands.target(old?.app) else { return nil }
        var last = read(app), same = 0
        while true {
            try? await Task.sleep(for: .milliseconds(45))
            if Task.isCancelled { return last }
            app = Hands.target(old?.app) ?? app
            let now = read(app)
            let t = Date().timeIntervalSince(start)
            // An empty old text means the app was only just opened, so there is nothing to compare with.
            let changed = old.map { !$0.text.isEmpty && ($0.pid != now.pid || $0.text != now.text) } ?? true
            same = now.text == last.text ? same + 1 : 0
            if !now.busy, same >= (changed ? 2 : 5) { return now }
            if t > (now.busy ? 6 : limit) { return now }
            last = now
        }
    }

    /// Picture of the front window, for apps that can't be read as text. Clicks on it use its own pixels.
    /// `sharp` is for small print: more than twice the detail, and three times the tokens.
    static func picture(_ s: Snapshot, sharp: Bool = false) async -> (jpeg: Data, scale: CGFloat)? {
        guard pretend == nil, CGPreflightScreenCaptureAccess(), s.frame.width > 1,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let win = content.windows.filter({ $0.owningApplication?.processID == s.pid && $0.windowLayer == 0 })
                  .min(by: { distance($0.frame, s.frame) < distance($1.frame, s.frame) }) else { return nil }
        let scale = min(sharp ? 2 : 1, (sharp ? 2200 : 1280) / max(win.frame.width, win.frame.height))
        let c = SCStreamConfiguration()
        c.width = Int(win.frame.width * scale); c.height = Int(win.frame.height * scale); c.showsCursor = false
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: c),
              let jpg = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return nil }
        return (jpg, scale)
    }

    /// Picture of the whole screen the user is working on, without anything of Flick's own.
    static func everything(near f: CGRect?) async -> (jpeg: Data, scale: CGFloat, origin: CGPoint)? {
        guard CGPreflightScreenCaptureAccess(), let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let mid = f.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGEvent(source: nil)?.location ?? .zero
        guard let d = c.displays.first(where: { $0.frame.contains(mid) }) ?? c.displays.first else { return nil }
        let k = SCStreamConfiguration(), scale = min(1, 1568 / max(d.frame.width, d.frame.height))
        k.width = Int(d.frame.width * scale); k.height = Int(d.frame.height * scale); k.showsCursor = false
        let mine = c.applications.filter { $0.processID == getpid() }
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: []), configuration: k),
              let jpg = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return nil }
        return (jpg, scale, d.frame.origin)
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }
}

// MARK: - Reading

private let keys = [
    "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue", "AXPosition", "AXSize",
    "AXEnabled", "AXFocused", "AXSelected", "AXChildren", "AXElementBusy", "AXHelp",
] as CFArray

private let names: [String: String] = [
    "AXButton": "button", "AXMenuButton": "menubutton", "AXPopUpButton": "popup", "AXCheckBox": "checkbox",
    "AXRadioButton": "radio", "AXLink": "link", "AXTextField": "field", "AXSearchField": "field", "AXTextArea": "field",
    "AXComboBox": "field", "AXSlider": "slider", "AXIncrementor": "stepper", "AXMenuItem": "menuitem", "AXRow": "row",
    "AXCell": "cell", "AXDisclosureTriangle": "toggle", "AXStaticText": "text", "AXHeading": "heading", "AXImage": "image",
    "AXDateTimeArea": "field", "AXColorWell": "button", "AXDockItem": "button",
]
private let skip: Set<String> = ["AXScrollBar", "AXMenuBar", "AXGrowArea", "AXRuler", "AXSplitter", "AXMatte", "AXValueIndicator"]
private let leaf: Set<String> = ["text", "field", "slider", "stepper", "image"]
private let wraps: Set<String> = ["row", "cell", "link", "button", "menubutton", "menuitem", "heading", "radio", "checkbox", "popup", "toggle"]

private struct Reader {
    let app: NSRunningApplication
    var items: [Item] = []
    var seen = 0
    var busy = false
    var full = false
    var url = ""
    /// Popovers and sheets that hang off a button, such as the share sheet. They lie on top and may reach past the window.
    var over: [AXUIElement] = []
    let start = Date()

    init(app: NSRunningApplication) { self.app = app }

    mutating func read() -> Snapshot {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        let win: AXUIElement? = root.element("AXFocusedWindow") ?? root.element("AXMainWindow") ?? root.elements("AXWindows").first
        var frame = CGRect.zero
        var title = ""
        if let win {
            frame = win.frame ?? .zero
            title = win.string("AXTitle") ?? ""
            for c in win.elements("AXChildren") { walk(c, clip: frame, depth: 0) }
        }
        let under = items.count
        while !over.isEmpty { walk(over.removeFirst(), clip: .infinite, depth: 0) }
        // Open menus hang off the application, not the window.
        for c in root.elements("AXChildren") where c.string("AXRole") == "AXMenu" {
            walk(c, clip: .infinite, depth: 0)
        }
        var out = "app \(app.localizedName ?? "?")"
        out += win == nil ? " (no window open)" : " | window \(title.isEmpty ? "untitled" : clean(title, 100))"
        if !url.isEmpty { out += "\nurl \(url.prefix(200))" }
        for (i, it) in items.enumerated() {
            if i == under { out += "\non top of the window:" }
            out += "\n\(i + 1) \(it.role)"
            if !it.label.isEmpty { out += " \(it.label)" }
            if !it.value.isEmpty { out += " = \(it.value)" }
            out += it.marks
        }
        if full { out += "\n(more not shown, scroll to reach it)" }
        return Snapshot(app: app, window: win, frame: frame, items: items, text: out, url: url, busy: busy,
                        ms: Int(Date().timeIntervalSince(start) * 1000))
    }

    mutating func walk(_ el: AXUIElement, clip: CGRect, depth: Int) {
        seen += 1
        if items.count >= 300 || seen > 4000 || depth > 60 || Date().timeIntervalSince(start) > 1.5 { full = true; return }
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, keys, AXCopyMultipleAttributeOptions(), &raw) == .success,
              let v = raw as? [AnyObject], v.count == 14 else { return }
        let axRole = v[0] as? String ?? ""
        if skip.contains(axRole) { return }
        if let s = v[1] as? String, ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(s) { return }
        if v[12] as? Bool == true { busy = true }

        let frame = CGRect(origin: point(v[6]), size: size(v[7]))
        let sized = frame.width > 1 && frame.height > 1
        if sized, !frame.intersects(clip) { return }
        if !sized, axRole == "AXMenuItem" || axRole == "AXMenu" { return }

        if axRole == "AXWebArea", url.isEmpty, let u = el.any("AXURL") as? URL { url = u.absoluteString }
        if axRole == "AXWebArea", let p = el.any("AXLoadingProgress") as? Double, p < 1 { busy = true }

        let sub = v[1] as? String ?? ""
        var role = names[axRole] ?? ""
        if sub == "AXSwitch" { role = "switch" } else if sub == "AXTabButton" { role = "tab" }
        let secret = sub == "AXSecureTextField"

        var label = [v[2], v[3]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        if label.isEmpty, role == "field" { label = v[5] as? String ?? "" }
        var value = ""
        switch v[4] {
        case let s as String: value = s
        case let n as NSNumber: value = n.stringValue
        default: break
        }
        var marks = ""
        if ["checkbox", "radio", "switch", "tab", "toggle"].contains(role) {
            if value == "1" { marks += role == "tab" || role == "radio" ? " (selected)" : " (on)" }
            value = ""
        } else if v[10] as? Bool == true, role != "text" { marks += " (selected)" }
        if v[9] as? Bool == true, role == "field" { marks += " (focused)" }
        if v[8] as? Bool == false, !role.isEmpty, role != "text" { marks += " (off)" }
        if secret { value = ""; marks += " (password)" }

        if role == "text" {
            let t = clean(value.isEmpty ? label : value, 400)
            if !t.isEmpty, sized, !["|", "·", "•", "-"].contains(t) { items.append(Item(el: el, role: role, label: t, value: "", marks: "", frame: frame)) }
            return
        }
        label = clean(label, 160)
        value = role == "field" ? value.prefix(2000).split(separator: "\n", omittingEmptySubsequences: false).prefix(60).map { clean(String($0), 400) }.joined(separator: "\\n") : clean(value, 80)
        if role == "image", label.isEmpty { return }

        // Reserve the parent's place so ids stay in reading order.
        let at = items.count
        let listed = !role.isEmpty && role != "heading" && role != "cell" && sized
        if listed { items.append(Item(el: el, role: role, label: label, value: value == label ? "" : value, marks: marks, frame: frame)) }
        if leaf.contains(role) { return }

        let inner = sized && (axRole == "AXScrollArea" || axRole == "AXWebArea") ? clip.intersection(frame) : clip
        if !(listed && !label.isEmpty && role != "row" && role != "popup" && role != "menubutton" && role != "menuitem") {
            for c in children(el, axRole, v[11]) {
                if depth > 0, c.string("AXRole") == "AXPopover" { over.append(c) } else { walk(c, clip: inner, depth: depth + 1) }
            }
        } else if url.isEmpty {
            // The words of a labelled button are known, but something may have opened from it.
            for c in v[11] as? [AXUIElement] ?? [] where c.string("AXRole") == "AXPopover" { over.append(c) }
        }

        // A row or unlabelled button takes its words from inside it.
        if listed, wraps.contains(role), at < items.count {
            let below = items[(at + 1)...]
            if label.isEmpty {
                var parts: [String] = []
                for b in below where b.isText || b.role == "image" { if !parts.contains(b.label) { parts.append(b.label) } }
                items[at].label = clean(parts.joined(separator: " · "), 260)
            }
            let keep = below.filter { !$0.isText && $0.role != "image" && !($0.role == "row" && $0.label.isEmpty) }
            items.replaceSubrange((at + 1)..., with: keep)
            if items[at].label.isEmpty, role == "row" || role == "link" {
                if keep.isEmpty, role == "row" { items.remove(at: at) }
            }
            if items.indices.contains(at), items[at].label.isEmpty, role == "button" || role == "link", let h = v[13] as? String, !h.isEmpty {
                items[at].label = clean(h, 80)
            }
        }
    }

    func children(_ el: AXUIElement, _ role: String, _ all: AnyObject) -> [AXUIElement] {
        if role == "AXTable" || role == "AXOutline" {
            let rows = el.elements("AXVisibleRows")
            if !rows.isEmpty { return rows }
        } else if role == "AXList" || role == "AXGrid" {
            let some = el.elements("AXVisibleChildren")
            if !some.isEmpty { return some }
        }
        return all as? [AXUIElement] ?? []
    }

    func clean(_ s: String, _ n: Int) -> String {
        guard !s.isEmpty else { return "" }
        let cut = s.count > n * 2 ? String(s.prefix(n * 2)) : s
        let t = cut.split(whereSeparator: { $0.isWhitespace || $0.isNewline || $0 == "\u{FFFC}" }).joined(separator: " ")
        return t.count > n ? t.prefix(n) + "…" : t
    }

    func point(_ v: AnyObject) -> CGPoint {
        var p = CGPoint.zero
        if CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
        return p
    }
    func size(_ v: AnyObject) -> CGSize {
        var s = CGSize.zero
        if CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgSize, &s) }
        return s
    }
}

// MARK: - Small helpers

extension AXUIElement {
    func any(_ k: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(self, k as CFString, &v) == .success ? v : nil
    }
    func string(_ k: String) -> String? { any(k) as? String }
    func elements(_ k: String) -> [AXUIElement] { any(k) as? [AXUIElement] ?? [] }
    func element(_ k: String) -> AXUIElement? {
        guard let v = any(k), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    var frame: CGRect? {
        guard let p = any("AXPosition"), let s = any("AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &r.origin)
        AXValueGetValue(s as! AXValue, .cgSize, &r.size)
        return r
    }
}
