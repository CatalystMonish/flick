import AppKit
import SwiftUI

@MainActor @Observable
final class Deck {
    var status = "Ready"
    var hotkey = "⌃ Space"
    var live = false
    var free = false
    var all = true
    var named: Bool { !all }
    var drawn = false
    var guarded = true
    var option = false
    var login = false
    var speed: Claude.Speed = .balanced
    var facts: [Memory.Fact] = []
    var memory = false
    /// The file as it was before the last delete.
    var undo: String?
    enum Tap { case free, named, wipe, guarded, option, login, speed(Claude.Speed), edit, setup, quit }
    var tap: (Tap) -> Void = { _ in }

    func read() { facts = Memory().facts }
    func forget(_ f: Memory.Fact) {
        var m = Memory(); let old = m.raw
        m.remove(f)
        if (try? m.save()) != nil { undo = old; read() }
    }
    func restore() { if let undo, (try? Memory(undo).save()) != nil { self.undo = nil; read() } }
}

/// The menu bar popup.
struct DeckView: View {
    @Bindable var d: Deck

    var body: some View {
        ZStack {
            if d.memory { memory } else { main }
        }
        .frame(width: 304, height: 476, alignment: .top)
        .background(Look.base, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        .padding(24)
        .environment(\.colorScheme, .dark)
        .font(.system(size: 13.5)).foregroundStyle(.white)
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(nsImage: Look.mark).resizable().interpolation(.high).antialiased(true).scaledToFit().frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Flick").font(.system(size: 16, weight: .semibold))
                    Text(d.status).font(.system(size: 12)).foregroundStyle(d.live ? AnyShapeStyle(Look.ember) : AnyShapeStyle(.white.opacity(0.55)))
                }
            }.padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 12)

            Toggle(isOn: on(\.free, .free)) { two("Always listen", d.free ? d.all ? "Just say what you want" : "Say “Flick” and what you want" : "Or double tap \(d.hotkey)") }
                .toggleStyle(Switch())
            Toggle(isOn: on(\.named, .named)) { two("Only when I say “Flick”", "Ignore talk that isn’t for it") }
                .toggleStyle(Switch())
            line
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Model")
                    Spacer()
                    Text(d.speed.model).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
                HStack(spacing: 2) {
                    ForEach(Claude.Speed.allCases, id: \.self) { s in
                        Button { d.tap(.speed(s)) } label: {
                            Text(s.short).font(.system(size: 12.5, weight: .medium)).foregroundStyle(d.speed == s ? .black : .white.opacity(0.75))
                                .frame(maxWidth: .infinity, minHeight: 26)
                                .background(d.speed == s ? .white : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(d.speed == s ? .isSelected : [])
                    }
                }.padding(3).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.padding(.horizontal, 10).padding(.vertical, 6)
            line
            Button { d.read(); d.undo = nil; d.memory = true } label: {
                HStack {
                    Text("What I remember")
                    Spacer()
                    Text("\(d.facts.count)").monospacedDigit().foregroundStyle(.white.opacity(0.55))
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }.buttonStyle(Row())
            line
            Toggle("Ask before sending or deleting", isOn: on(\.guarded, .guarded)).toggleStyle(Switch())
            Toggle("Use ⌥ Space instead", isOn: on(\.option, .option)).toggleStyle(Switch())
            Toggle("Open at login", isOn: on(\.login, .login)).toggleStyle(Switch())
            Spacer(minLength: 0)
            line
            HStack(spacing: 0) {
                Button("Setup") { d.tap(.setup) }.buttonStyle(Row())
                if d.drawn { Button { d.tap(.wipe) } label: { Text("Clear screen").foregroundStyle(Look.ember).fixedSize().frame(maxWidth: .infinity) }.buttonStyle(Row()) }
                Button { d.tap(.quit) } label: { Text("Quit").frame(maxWidth: .infinity, alignment: .trailing) }.buttonStyle(Row())
            }.foregroundStyle(.white.opacity(0.75))
        }.padding(10)
    }

    private var memory: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { d.memory = false } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                    Text("What I remember").font(.system(size: 14.5, weight: .semibold))
                }
            }.buttonStyle(Row()).accessibilityLabel("Back")
            if d.facts.isEmpty {
                VStack(spacing: 6) {
                    Text("Nothing yet").font(.system(size: 14, weight: .medium))
                    Text("Say “remember that” and anything you want kept.").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                }.padding(.horizontal, 36).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach([true, false], id: \.self) { asked in
                            let some = d.facts.filter { $0.asked == asked }
                            if !some.isEmpty {
                                Text(asked ? "You asked me to remember" : "I picked this up").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 2)
                                ForEach(Array(some.enumerated()), id: \.offset) { _, f in Known(f: f) { d.forget(f) } }
                            }
                        }
                    }
                }.scrollIndicators(.automatic)
            }
            line
            HStack(spacing: 0) {
                Button("Edit as text") { d.tap(.edit) }.buttonStyle(Row())
                if d.undo != nil { Button { d.restore() } label: { Text("Undo delete").foregroundStyle(Look.ember).frame(maxWidth: .infinity, alignment: .trailing) }.buttonStyle(Row()) }
            }.foregroundStyle(.white.opacity(0.75))
        }.padding(10)
    }

    private var line: some View { Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6) }
    private func two(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(a); Text(b).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }.padding(.vertical, 5)
    }
    private func on(_ k: KeyPath<Deck, Bool>, _ t: Deck.Tap) -> Binding<Bool> { Binding { d[keyPath: k] } set: { _ in d.tap(t) } }
}

private struct Known: View {
    let f: Memory.Fact
    let forget: () -> Void
    @State private var over = false
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(f.text).font(.system(size: 13)).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
            Button(action: forget) { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(over ? 0.8 : 0.3)).frame(width: 20, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Forget this")
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 7)
        .background(.white.opacity(over ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { over = $0 }
    }
}

/// Hangs under the menu bar icon and goes away on a click elsewhere or escape.
final class DeckPanel: NSPanel {
    var onClose: () -> Void = {}
    private var watch: Any?
    override var canBecomeKey: Bool { true }

    init(_ d: Deck) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 352, height: 524), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .utilityWindow
        contentView = NSHostingView(rootView: DeckView(d: d))
    }

    /// `spot` is the icon in the menu bar, in screen coordinates.
    func open(under spot: NSRect, key: Bool = true) {
        let screen = (NSScreen.screens.first { $0.frame.intersects(spot) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(spot.midX - 176, screen.minX - 16), screen.maxX - 336)
        setFrameOrigin(NSPoint(x: x, y: spot.minY - 6 - 500))
        if key { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
        watch = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.shut() } }
    }
    func shut() {
        if let watch { NSEvent.removeMonitor(watch) }
        watch = nil
        guard isVisible else { return }
        orderOut(nil); onClose()
    }
    override func cancelOperation(_: Any?) { shut() }
}
