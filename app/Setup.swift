// The guided setup: what's ready, what isn't, and one button for each step.
import AVFoundation
import AppKit
import Speech
import SwiftUI

@MainActor final class Setup: ObservableObject {
    enum AI: Equatable {
        case checking
        case noOllama  // The app isn't installed.
        case asleep  // Installed, but not running.
        case noModel
        case ready
        case broken(String)
    }

    @Published var accessibility = AXIsProcessTrusted()
    @Published var ai = AI.checking
    @Published var microphone = Setup.voiceAllowed
    @Published var test = ""  // How the test went.
    @Published var testing = false

    static var voiceAllowed: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
    static var ollama: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama")
            ?? ["/Applications/Ollama.app"].map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    var isReady: Bool {
        accessibility && ai == .ready
    }

    // Finds out what's there. Starts Ollama if it's only asleep.
    func check(_ connection: Connection, wake: Bool = true) async {
        accessibility = AXIsProcessTrusted()
        microphone = Setup.voiceAllowed
        for attempt in 0..<12 {
            do {
                let models = try await connection.models()
                ai = models.contains(connection.model) ? .ready : .noModel
                return
            } catch is CancellationError { return } catch {
                guard let app = Setup.ollama else { ai = .noOllama; return }
                guard wake else { ai = .asleep; return }
                if attempt == 0 {
                    ai = .checking
                    let quietly = NSWorkspace.OpenConfiguration()
                    quietly.activates = false
                    _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: quietly)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        ai = .asleep
    }

    // A real question with a real answer, so “ready” means that it works.
    func tryIt(_ connection: Connection) async {
        testing = true
        test = "Asking the AI. The first time takes longer…"
        defer { testing = false }
        do {
            let start = Date()
            await connection.warmUp()
            let loaded = Date()
            let screen = Screen(app: "Notes", window: "Notes", items: [
                Item(id: 1, kind: "button", name: "New Note"), Item(id: 2, kind: "button", name: "Delete"),
            ])
            let reply = try await connection.think([
                Message(role: "system", content: Agent.prompt),
                Message(role: "user", content: "Request: make a new note"),
                Message(role: "user", content: Agent.describe(screen)),
            ])
            let step = try Step.parse(reply)
            let answer = Date().timeIntervalSince(loaded)
            guard ["press", "menu", "key"].contains(step.action) else {
                test = "It answers, but not well. Try a stronger model."
                return
            }
            test = String(format: "It works. Loading took %.0f s, and one step takes %.1f s.",
                loaded.timeIntervalSince(start), answer)
                + (answer > 6 ? " That's slow. Close other big apps, or pick a smaller model." : "")
        } catch { test = error.localizedDescription }
    }

    func allowVoice(_ done: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.microphone = Setup.voiceAllowed
                        // macOS asks only once. After a no, only its settings help.
                        if !self.microphone { Setup.openPrivacy("Microphone") }
                        done()
                    }
                }
            }
        }
    }

    static func openPrivacy(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page)") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: Model
    @ObservedObject var setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(setup.isReady ? "Cue is ready" : "Set up Cue").font(.system(.title2, design: .rounded).weight(.semibold))
                Text(setup.isReady ? "Everything it needs is in place." : "Two things it needs, and one that's optional.")
                    .foregroundColor(.secondary)
            }
            StepRow(number: 1, done: setup.accessibility, title: "Let it use your apps",
                detail: setup.accessibility
                    ? "It can press buttons and type for you."
                    : "In the page that opens, switch on Cue. This turns green by itself.\nAlready on? Select Cue there, press −, then + and add it again. macOS needs that after an update.")
            {
                if !setup.accessibility {
                    Button("Open the page") { model.askForAccess() }
                    Button("Show the app") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                }
            }
            StepRow(number: 2, done: setup.ai == .ready,
                title: "Give it an AI", detail: aiText)
            {
                switch setup.ai {
                case .noOllama:
                    Button("Get Ollama") { NSWorkspace.shared.open(URL(string: "https://ollama.com/download/mac")!) }
                    Button("Check again") { model.refresh() }
                case .asleep, .broken: Button("Try again") { model.refresh() }
                case .noModel:
                    if model.downloading {
                        ProgressView(value: model.downloaded).tint(Look.accent)
                        Button("Pause") { model.stopDownload() }
                    } else {
                        Button("Download") { model.download() }
                    }
                case .ready:
                    Button("Test it") { Task { await setup.tryIt(model.connection) } }.disabled(setup.testing)
                case .checking: ProgressView().controlSize(.small)
                }
            }
            if !setup.test.isEmpty {
                Text(setup.test).font(.callout).foregroundColor(.secondary).padding(.leading, 34)
            }
            StepRow(number: 3, done: setup.microphone, title: "Talk to it (optional)",
                detail: setup.microphone ? "Press Option+Space anywhere and speak." : "Without this, you can still type.")
            {
                if !setup.microphone { Button("Allow the microphone") { setup.allowVoice {} } }
            }
            HStack {
                Spacer()
                Button(setup.isReady ? "Start" : "Later") { model.page = .chat }
                    .buttonStyle(Pill(strong: setup.isReady))
                    .keyboardShortcut(setup.isReady ? .defaultAction : .cancelAction)
            }
        }
        .buttonStyle(Pill())
    }

    private var aiText: String {
        switch setup.ai {
        case .checking: return "Checking…"
        case .noOllama: return "It runs in Ollama, a free app. Download it, open it once, then come back."
        case .asleep: return "Ollama is installed but doesn't start. Open it from Applications."
        case .noModel:
            return model.downloading
                ? model.status
                : "Ollama is ready. Now it needs the model \(model.modelName), \(Service.size(model.modelName)). It's free and stays on this Mac."
        case .ready: return "\(model.modelName) runs on this Mac. It's free and private."
        case .broken(let why): return why
        }
    }
}

struct StepRow<Buttons: View>: View {
    let number: Int
    let done: Bool
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundColor(done ? .green : .secondary)
                .accessibilityLabel(done ? "Done" : "To do")
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(.headline, design: .rounded))
                Text(detail).font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack { buttons }
            }
        }
        .card()
    }
}
