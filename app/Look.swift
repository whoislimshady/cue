// How it looks: the colors, the moving sound bars, and the shared pieces.
import AppKit
import SwiftUI

enum Look {
    static let navy = Color(red: 0.05, green: 0.10, blue: 0.27)
    static let blue = Color(red: 0.13, green: 0.25, blue: 0.60)
    static let deep = LinearGradient(colors: [Color(red: 0.16, green: 0.30, blue: 0.68), Color(red: 0.07, green: 0.14, blue: 0.38)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let amber = Color(red: 0.96, green: 0.70, blue: 0.27)
    // Dark blue can't be read on a dark window. There it's a lighter one.
    static let accent = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.56, green: 0.69, blue: 1.0, alpha: 1)
            : NSColor(red: 0.11, green: 0.22, blue: 0.56, alpha: 1)
    })
    static let card = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.62, green: 0.72, blue: 1.0, alpha: 0.09) : NSColor(white: 1, alpha: 0.66)
    })
    static let line = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.10) : NSColor(red: 0.10, green: 0.20, blue: 0.50, alpha: 0.11)
    })
    // A breath of blue over the see-through window.
    static let wash = LinearGradient(colors: [Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.07, green: 0.12, blue: 0.32, alpha: 0.72) : NSColor(red: 0.80, green: 0.86, blue: 1.0, alpha: 0.62)
    }), Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.03, green: 0.05, blue: 0.14, alpha: 0.72) : NSColor(red: 0.96, green: 0.97, blue: 1.0, alpha: 0.62)
    })], startPoint: .top, endPoint: .bottom)
    static let corner: CGFloat = 22
}

// How loud it is right now, from 0 to 1. The bars look at it for each frame, so
// it doesn't make the whole window draw again.
final class Sound {
    private(set) var level = 0.0
    func hear(_ new: Double) { level = max(min(1, max(0, new)), level * 0.82) }
    func quiet() { level = 0 }

    // From the loudness of the samples. Speech lies between about -50 and -12 dB.
    static func level(rms: Double) -> Double {
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 50) / 38))
    }
}

enum Mood { case idle, listening, working, speaking, asking }

// Sound bars. They follow your voice, run while it works, and pulse
// while it speaks.
struct Bars: View {
    let mood: Mood
    let sound: Sound
    var count = 5
    var color = Look.amber
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || mood == .idle || mood == .asking)) { time in
            Canvas { canvas, size in
                let now = time.date.timeIntervalSinceReferenceDate
                let step = size.width / CGFloat(count)
                for index in 0..<count {
                    let height = max(step * 0.55, size.height * Bars.height(
                        index, count, mood, sound.level, still ? 0 : now))
                    let bar = CGRect(
                        x: step * CGFloat(index) + step * 0.225, y: (size.height - height) / 2,
                        width: step * 0.55, height: height)
                    canvas.fill(Path(roundedRect: bar, cornerRadius: step * 0.275), with: .color(color))
                }
            }
        }
        .accessibilityHidden(true)
    }

    // The part of the full height, from 0 to 1.
    static func height(_ index: Int, _ count: Int, _ mood: Mood, _ level: Double, _ now: Double) -> Double {
        let place = count < 2 ? 0 : Double(index) / Double(count - 1) * 2 - 1  // -1 to 1
        let hill = 1 - 0.75 * place * place  // Higher in the middle.
        let i = Double(index)
        switch mood {
        case .idle, .asking: return hill * (index % 2 == 0 ? 0.8 : 0.5)
        case .listening:
            let breath = 0.10 + 0.04 * sin(now * 2.4 + i * 0.5)
            return min(1, breath + level * hill * (0.45 + 0.55 * abs(sin(now * 6.5 + i * 1.9))))
        case .working: return 0.22 + 0.68 * pow(max(0, sin(now * 4.2 - i * 0.75)), 2)
        case .speaking:
            return min(1, 0.18 + hill * (0.25 + 0.55 * level) * abs(sin(now * 5 + i * 1.3)))
        }
    }
}

// The icon, alive.
struct Badge: View {
    let mood: Mood
    let sound: Sound
    var size: CGFloat = 38
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(Look.deep)
                .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18)))
                .shadow(color: Look.blue.opacity(0.35), radius: 5, y: 2)
            if mood == .asking {
                Image(systemName: "hand.raised.fill").font(.system(size: size * 0.42)).foregroundColor(Look.amber)
            } else {
                // The logo. Its light glows with your voice, and with Cue's.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still || mood == .idle)) { time in
                    let now = time.date.timeIntervalSinceReferenceDate
                    let glow = still || mood == .idle ? 0.35 : mood == .working ? 0.5 + 0.4 * sin(now * 5) : 0.35 + 0.65 * sound.level
                    Logo(glow: glow).frame(width: size * 0.68, height: size * 0.68)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// The window's see-through background, with round corners.
struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        let radius = Look.corner
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { area in
            NSColor.black.set()
            NSBezierPath(roundedRect: area, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct Pill: ButtonStyle {
    var strong = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.callout, design: .rounded).weight(.medium))
            .padding(.horizontal, 13).padding(.vertical, 6)
            .foregroundColor(strong ? .white : .primary)
            .background(Capsule().fill(strong ? AnyShapeStyle(Look.deep) : AnyShapeStyle(Look.card)))
            .overlay(Capsule().strokeBorder(strong ? Color.white.opacity(0.16) : Look.line))
            .shadow(color: strong ? Look.blue.opacity(scheme == .dark ? 0.5 : 0.25) : .clear, radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

struct RoundButton: View {
    let icon: String
    let name: String
    var strong = false
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: strong ? 14 : 12, weight: .semibold))
                .foregroundColor(strong ? .white : .secondary)
                .frame(width: strong ? 32 : 26, height: strong ? 32 : 26)
                .background(Circle().fill(strong ? AnyShapeStyle(Look.deep) : AnyShapeStyle(Color.primary.opacity(over ? 0.13 : 0.06))))
                .overlay(Circle().strokeBorder(strong ? Color.white.opacity(0.18) : .clear))
                .shadow(color: strong ? Look.blue.opacity(0.4) : .clear, radius: over ? 7 : 4, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

extension View {
    func card(_ fill: Color = Look.card) -> some View {
        padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Look.line))
    }
}

// A row you can click: it lifts a little under the mouse.
struct RowButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .card(over ? Look.accent.opacity(0.14) : Look.card)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: over)
            .onHover { over = $0 }
    }
}
