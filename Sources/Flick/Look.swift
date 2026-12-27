import AppKit
import SwiftUI

/// The spark and its colors. One warm color on near-black, used only where something is alive: listening, working, clicking.
enum Look {
    static let ember = Color(red: 1, green: 0.478, blue: 0.227), emberNS = NSColor(srgbRed: 1, green: 0.478, blue: 0.227, alpha: 1)
    static let base = Color(white: 0.07)
    static let glow = LinearGradient(colors: [Color(red: 1, green: 0.8, blue: 0.47), ember, Color(red: 0.96, green: 0.25, blue: 0.27)], startPoint: .top, endPoint: .bottom)

    /// The logo without its tile.
    static let mark: NSImage = Bundle.main.url(forResource: "mark", withExtension: "png").flatMap { NSImage(contentsOf: $0) } ?? NSImage()

    /// Rounded pointer with its tip at the origin, y going down, about 1 unit wide before its thick round outline.
    static func pointer(_ s: CGFloat, flip: Bool = false) -> CGPath {
        let y: CGFloat = flip ? -s : s, p = CGMutablePath()
        p.move(to: .zero)
        for q in [(1, 0.368), (0.568, 0.568), (0.368, 1)] { p.addLine(to: CGPoint(x: q.0 * s, y: q.1 * y)) }
        p.closeSubpath()
        return p
    }

    /// Outline of the spark in Resources/icon.svg.
    static func spark(_ n: CGFloat) -> CGPath {
        let k = n / 660, p = CGMutablePath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 182) * k, y: n - (y - 188) * k) }
        p.move(to: at(764, 200))
        for c: [CGFloat] in [[556, 178, 232, 302, 232, 566], [232, 724, 356, 838, 512, 838], [672, 838, 792, 720, 792, 566], [792, 474, 750, 418, 734, 350], [722, 298, 742, 254, 776, 226], [788, 215, 780, 201, 764, 200]] {
            p.addCurve(to: at(c[4], c[5]), control1: at(c[0], c[1]), control2: at(c[2], c[3]))
        }
        p.closeSubpath()
        return p
    }

    /// Menu bar version: one color, pointer cut out. Turns ember while the microphone stays on.
    static func glyph(live: Bool) -> NSImage {
        let i = NSImage(size: NSSize(width: 19, height: 19), flipped: false) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.setFillColor(live ? emberNS.cgColor : NSColor.black.cgColor)
            c.addPath(spark(r.width)); c.fillPath()
            c.setBlendMode(.clear); c.setLineJoin(.round); c.setLineWidth(r.width * 0.115)
            c.translateBy(x: r.width * 0.365, y: r.height * 0.565)
            c.addPath(pointer(r.width * 0.33, flip: true)); c.drawPath(using: .fillStroke)
            return true
        }
        i.isTemplate = !live
        i.accessibilityDescription = live ? "Flick, listening" : "Flick"
        return i
    }
}

/// Works in windows that are not in front, where the system switch turns grey.
struct Switch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 12) {
                c.label
                Spacer(minLength: 0)
                Capsule().fill(c.isOn ? AnyShapeStyle(Look.ember) : AnyShapeStyle(.white.opacity(0.16))).frame(width: 34, height: 20)
                    .overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.25), radius: 1, y: 1) }
                    .animation(.snappy(duration: 0.16), value: c.isOn)
            }.contentShape(Rectangle())
        }
        .buttonStyle(Row())
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// A full-width row that lights up under the pointer.
struct Row: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(.white.opacity(c.isPressed ? 0.12 : over ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}
