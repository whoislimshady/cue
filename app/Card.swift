// The small card at the bottom right, while the window is closed. It shows what
// you say and what it answers. You can mute it, end it, or open the window.
import SwiftUI

struct CardView: View {
    @ObservedObject var model: Model
    var open: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Badge(mood: model.mood, sound: model.sound, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Cue").font(.system(.subheadline, design: .rounded).weight(.semibold))
                    Text(state).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                RoundButton(icon: "arrow.up.left.and.arrow.down.right", name: "Open the window", action: open)
            }
            if !mine.isEmpty || !answer.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    if !mine.isEmpty {
                        Text(mine).font(.system(.callout, design: .rounded).weight(.medium))
                            .lineLimit(3).truncationMode(.head)
                    }
                    if !answer.isEmpty {
                        Text(answer).font(.system(.callout, design: .rounded))
                            .foregroundColor(.secondary).lineLimit(4)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
            }
            HStack(spacing: 8) {
                if model.conversing || model.mood != .idle {
                    Bars(mood: model.muted ? .idle : model.mood, sound: model.sound, count: 15,
                        color: model.muted ? .secondary : Look.accent)
                        .frame(height: 24)
                    CardButton(icon: model.muted ? "mic.slash.fill" : "mic.fill", name: model.muted ? "Unmute" : "Mute",
                        on: model.muted) { model.toggleMute() }
                    CardButton(icon: "xmark", name: "End", red: true) { model.end() }
                } else {
                    Button { model.converse() } label: {
                        Label("Talk", systemImage: "mic.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Pill(strong: true))
                }
            }
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var state: String {
        if model.muted { return "Muted" }
        switch model.mood {
        case .listening: return "Listening…"
        case .speaking: return "Speaking…"
        case .working: return model.status.isEmpty ? "Working…" : model.status
        case .asking: return "Waiting for your OK"
        case .idle: return model.status.isEmpty ? (model.wakes ? "Say “Hey Cue”" : "Ready. ⌥ Space to talk") : model.status
        }
    }

    // What you're saying now, else what you said last.
    private var mine: String {
        model.state == .listening ? model.input : model.lines.last { $0.mine }?.text ?? ""
    }
    // Only the answer to that, not an older one.
    private var answer: String {
        guard model.state != .listening, let last = model.lines.last, !last.mine else { return "" }
        return last.text
    }
}

struct CardButton: View {
    let icon: String
    let name: String
    var on = false
    var red = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(name, systemImage: icon)
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .foregroundColor(red ? .white : on ? Look.accent : .primary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule(style: .circular).fill(red ? Color(red: 0.78, green: 0.20, blue: 0.24) : Look.card))
                .overlay(Capsule(style: .circular).strokeBorder(red ? .clear : on ? Look.accent : Look.line))
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(name)
    }
}

// The logo: the letter C, with a cue light in its opening. The same drawing makes
// the app's icon.
struct Logo: View {
    var plain = false  // One color, for the menu bar.
    var glow = 0.38

    var body: some View {
        GeometryReader { area in
            let s = min(area.size.width, area.size.height)
            let ink = plain ? AnyShapeStyle(Color.black) : AnyShapeStyle(LinearGradient(
                colors: [.white, Color(red: 0.80, green: 0.87, blue: 1.0)], startPoint: .top, endPoint: .bottom))
            let light = plain ? AnyShapeStyle(Color.black) : AnyShapeStyle(LinearGradient(
                colors: [Color(red: 1.0, green: 0.86, blue: 0.52), Color(red: 0.97, green: 0.62, blue: 0.20)], startPoint: .top, endPoint: .bottom))
            ZStack {
                Circle().trim(from: 0.115, to: 0.885)
                    .stroke(ink, style: StrokeStyle(lineWidth: s * 0.156, lineCap: .round))
                    .frame(width: s * 0.68, height: s * 0.68)
                if !plain {
                    Circle().fill(Color(red: 1, green: 0.72, blue: 0.3).opacity(min(1, glow)))
                        .frame(width: s * (0.30 + 0.18 * glow), height: s * (0.30 + 0.18 * glow)).blur(radius: s * 0.058).offset(x: s * 0.34)
                }
                Circle().fill(light).frame(width: s * 0.19, height: s * 0.19).offset(x: s * 0.34)
            }
            .offset(x: -s * 0.02)
            .frame(width: area.size.width, height: area.size.height)
            .compositingGroup()
            .shadow(color: plain ? .clear : .black.opacity(0.28), radius: s * 0.03, y: s * 0.022)
        }
    }
}

struct AppIcon: View {  // Drawn at 1024, with the margins macOS wants.
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.22, green: 0.40, blue: 0.88), Color(red: 0.09, green: 0.18, blue: 0.50),
                    Color(red: 0.03, green: 0.06, blue: 0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                    .fill(RadialGradient(colors: [.white.opacity(0.24), .clear], center: .init(x: 0.28, y: 0.05), startRadius: 0, endRadius: 620)))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 5))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.32), radius: 14, y: 11)
            Logo().frame(width: 590, height: 590)
        }
        .frame(width: 1024, height: 1024)
    }
}
