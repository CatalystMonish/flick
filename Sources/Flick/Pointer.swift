import AppKit

/// Flick's own cursor. It glides to whatever is being clicked while the user's pointer stays where it is.
@MainActor
final class Pointer {
    static let shared = Pointer()
    private let side: CGFloat = 80
    private let win: NSPanel
    private let arrow = CAShapeLayer(), ring = CAShapeLayer()
    private var gone: Task<Void, Never>?

    private init() {
        win = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        win.isOpaque = false; win.backgroundColor = .clear; win.hasShadow = false
        win.level = .screenSaver
        win.ignoresMouseEvents = true
        win.hidesOnDeactivate = false; win.isReleasedWhenClosed = false
        win.animationBehavior = .none
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
        v.wantsLayer = true
        win.contentView = v

        ring.path = CGPath(ellipseIn: CGRect(x: -18, y: -18, width: 36, height: 36), transform: nil)
        ring.position = CGPoint(x: 40, y: 40)
        ring.fillColor = Look.emberNS.withAlphaComponent(0.3).cgColor
        ring.strokeColor = Look.emberNS.cgColor; ring.lineWidth = 2
        ring.shadowColor = NSColor.black.cgColor; ring.shadowOpacity = 0.5; ring.shadowRadius = 2; ring.shadowOffset = .zero
        ring.opacity = 0

        // The rounded pointer from the logo. Its tip sits at the centre of the window. Ember with a white edge, so it is never mistaken for the Mac's own.
        let body = CAShapeLayer()
        for (l, color, width) in [(arrow, NSColor.white, 9.5), (body, Look.emberNS, 5.5)] {
            l.path = Look.pointer(15, flip: true)
            l.fillColor = color.cgColor; l.strokeColor = color.cgColor; l.lineWidth = width; l.lineJoin = .round
            l.contentsScale = 2
        }
        arrow.position = CGPoint(x: 43.5, y: 36.5)
        arrow.shadowColor = NSColor.black.cgColor; arrow.shadowOpacity = 0.45; arrow.shadowRadius = 4; arrow.shadowOffset = CGSize(width: 0, height: -2)
        arrow.addSublayer(body)
        ring.contentsScale = 2
        v.layer?.addSublayer(ring); v.layer?.addSublayer(arrow)
    }

    /// Starts moving and says how long it will take. `p` counts from the top left, like Accessibility does.
    func glide(to p: CGPoint) -> Double {
        gone?.cancel()
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let to = NSPoint(x: p.x - side / 2, y: top - p.y - side / 2)
        if !win.isVisible || win.alphaValue < 0.05 {
            // It sets off from the user's pointer, so the eye knows where to look.
            let m = NSEvent.mouseLocation
            win.setFrameOrigin(NSPoint(x: m.x - side / 2, y: m.y - side / 2))
            win.alphaValue = 1; win.orderFrontRegardless()
        }
        win.alphaValue = 1
        let d = hypot(win.frame.minX - to.x, win.frame.minY - to.y)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let t = still || d < 2 ? 0 : min(0.17, 0.08 + Double(d) / 10000)
        if t == 0 { win.setFrameOrigin(to) } else {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = t
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.2, 1)
                win.animator().setFrame(NSRect(origin: to, size: win.frame.size), display: false)
            }
        }
        leave(after: 2.5)
        return t
    }

    func press() {
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.3; grow.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        let g = CAAnimationGroup(); g.animations = [grow, fade]; g.duration = 0.38; g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(g, forKey: "press")
        let dip = CAKeyframeAnimation(keyPath: "transform.scale"); dip.values = [1, 0.82, 1]; dip.duration = 0.16
        arrow.add(dip, forKey: "dip")
    }

    func leave(after s: Double = 0.5) {
        gone?.cancel()
        gone = Task {
            try? await Task.sleep(for: .seconds(s))
            guard !Task.isCancelled else { return }
            vanish()
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { win.orderOut(nil) }
        }
    }

    private func vanish() {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0.2
        win.animator().alphaValue = 0
        NSAnimationContext.endGrouping()
    }

    /// For the action threads: go there, arrive, press.
    nonisolated static func show(_ p: CGPoint, press: Bool = true) {
        let t = DispatchQueue.main.sync { MainActor.assumeIsolated { shared.glide(to: p) } }
        if t > 0 { usleep(UInt32(t * 1_000_000)) }
        if press { DispatchQueue.main.async { MainActor.assumeIsolated { shared.press() } } }
    }
}
