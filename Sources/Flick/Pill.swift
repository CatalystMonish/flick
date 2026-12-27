import AppKit
import SwiftUI

@MainActor @Observable
final class Model {
    enum Phase: Equatable {
        case hidden, idle, listening, typing, hearing, working, asking(yesNo: Bool), done, failed
    }
    var phase: Phase = .hidden
    var text = ""
    var draft = ""
    var levels = [Float](repeating: 0, count: 5)
    var began = Date()
    var free = false
    var all = false
    var saved = false

    func level(_ v: Float) {
        // A silent room draws nothing, which matters when this stays on all day.
        let v = v < 0.006 ? 0 : v
        if v == 0, levels.allSatisfy({ $0 == 0 }) { return }
        levels.removeFirst()
        levels.append(min(1, v * 14))
    }
}

/// The whole interface: one dark pill at the bottom of the screen. Gone when there is nothing to say.
struct PillView: View {
    static var pace = 1.0
    @Bindable var m: Model
    var submit: () -> Void
    @FocusState private var focus: Bool

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if m.phase == .idle {
                // Always listening, nothing to do: as small as it can be while still showing that the microphone is on.
                bars.padding(.horizontal, 13).frame(height: 28)
                    .background(Look.base, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                    .accessibilityLabel("Flick is listening")
            } else if m.phase != .hidden {
                HStack(alignment: tall ? .top : .center, spacing: 12) {
                    mark.frame(width: 18, height: 20)
                    middle
                    trailing
                }
                // The pill may resize smoothly, but words swap at once. Fading them put old text under new text.
                .transaction { $0.animation = nil }
                .padding(.horizontal, 18).padding(.vertical, 13)
                .background(Look.base, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 44)
        .frame(width: 640, height: 280, alignment: .bottom)
        .animation(.snappy(duration: 0.16 * PillView.pace), value: m.phase)
        .environment(\.colorScheme, .dark)
        .font(.system(size: 14.5))
        .foregroundStyle(.white)
    }

    private var tall: Bool { m.phase == .done || m.phase == .failed }

    @ViewBuilder private var mark: some View {
        switch m.phase {
        case .listening: bars
        case .working, .hearing: Spinner()
        case .typing: Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.5))
        case .asking: Image(systemName: "questionmark").font(.system(size: 13, weight: .bold))
        case .done: Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
        case .failed: Image(systemName: "exclamationmark").font(.system(size: 13, weight: .bold))
        case .hidden, .idle: EmptyView()
        }
    }

    private var bars: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in Capsule().fill(Look.glow).frame(width: 2, height: 4 + 14 * CGFloat(m.levels[i])) }
        }.animation(.linear(duration: 0.06), value: m.levels)
    }

    @ViewBuilder private var middle: some View {
        if m.phase == .typing || m.phase == .asking(yesNo: false) {
            VStack(alignment: .leading, spacing: 8) {
                if m.phase != .typing { Text(m.text).fixedSize(horizontal: false, vertical: true) }
                TextField("", text: $m.draft, prompt: Text(m.phase == .typing ? "What should I do?" : "Answer").foregroundStyle(.white.opacity(0.4)))
                    .textFieldStyle(.plain).tint(.white).focused($focus).onSubmit(submit)
                    .onAppear { focus = true }
                    .accessibilityLabel(m.phase == .typing ? "What should I do?" : "Answer")
            }.frame(width: 420)
        } else {
            Cap(width: 440) { Text(m.text.isEmpty ? "Listening" : m.text)
                .foregroundStyle(m.text.isEmpty || m.phase == .hearing ? .white.opacity(0.5) : .white)
                .lineLimit(tall ? 7 : m.phase == .listening ? 3 : 1)
                .truncationMode(m.phase == .listening ? .head : .tail)
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        switch m.phase {
        case .working:
            TimelineView(.periodic(from: .now, by: 0.1)) { c in
                Text(String(format: "%.1f", max(0, c.date.timeIntervalSince(m.began)))).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.45))
            }
        case .asking(yesNo: true):
            Text(m.free ? "return or “\(m.all ? "yes" : "Flick, yes")”   esc no" : "return yes   esc no").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).fixedSize()
        case .done where m.saved:
            Text("saved to memory").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.45)).fixedSize().padding(.top, 2)
        default: EmptyView()
        }
    }
}

/// As wide as its text, up to a limit.
private struct Cap: Layout {
    var width: CGFloat
    func sizeThatFits(proposal p: ProposedViewSize, subviews v: Subviews, cache _: inout ()) -> CGSize {
        v[0].sizeThatFits(ProposedViewSize(width: min(p.width ?? width, width), height: p.height))
    }
    func placeSubviews(in b: CGRect, proposal _: ProposedViewSize, subviews v: Subviews, cache _: inout ()) {
        v[0].place(at: b.origin, proposal: ProposedViewSize(b.size))
    }
}

private struct Spinner: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Circle().trim(from: 0, to: 0.7).stroke(Look.ember, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 14, height: 14)
            .rotationEffect(.degrees(on && !still ? 360 : 0))
            .animation(still ? nil : .linear(duration: 0.7).repeatForever(autoreverses: false), value: on)
            .onAppear { on = true }
    }
}

/// Floats over everything and never takes focus from the app being used, except while typing into it.
final class PillPanel: NSPanel {
    var typing = false
    override var canBecomeKey: Bool { typing }

    init(_ view: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 280), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: view)
    }

    func show(typing t: Bool) {
        typing = t
        // Clicks pass through unless there is something to type into or read.
        ignoresMouseEvents = !t
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let f = screen?.visibleFrame { setFrameOrigin(NSPoint(x: f.midX - 320, y: f.minY)) }
        if t { makeKeyAndOrderFront(nil) } else {
            if isKeyWindow { orderOut(nil) }
            orderFrontRegardless()
        }
    }
}
