// The window, the menus and the keyboard shortcuts.
import AppKit
import Carbon.HIToolbox
import SwiftUI

struct BarView: View {
    @ObservedObject var model: Model
    var hide: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.page == .setup {
                SetupView(model: model, setup: model.setup)
            } else if model.page == .settings {
                ScrollView { SettingsView(model: model) }
                    .frame(height: min(740, (NSScreen.main?.visibleFrame.height ?? 800) - 160))
            } else if model.state == .listening || model.conversing {
                ListeningView(model: model)
            } else if model.lines.isEmpty {
                WelcomeView(model: model)
            } else {
                ChatView(model: model)
            }
            if let question = model.question { QuestionView(model: model, question: question, decide: model.decide) }
            if model.page == .chat, !model.allowed || model.setup.ai == .noModel || model.setup.ai == .noOllama {
                HStack {
                    Image(systemName: "wrench.and.screwdriver").foregroundColor(.secondary)
                    Text("Setup isn't finished.").font(.callout)
                    Spacer()
                    Button("Continue") { model.page = .setup; model.refresh() }.buttonStyle(Pill(strong: true))
                }
                .card()
            }
            if model.page == .chat { inputBar }
        }
        .padding(16)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .animation(still ? nil : .easeOut(duration: 0.18), value: model.mood)
    }

    private var header: some View {
        HStack(spacing: 11) {
            Badge(mood: model.mood, sound: model.sound)
            VStack(alignment: .leading, spacing: 1) {
                Text("Cue").font(.system(.headline, design: .rounded))
                Text(subtitle).font(.callout).foregroundColor(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if model.page == .chat {
                modelMenu
                RoundButton(icon: "gearshape.fill", name: "Settings") { model.page = .settings }
            } else {
                RoundButton(icon: "chevron.left", name: "Back") { model.page = .chat; model.refresh() }
            }
            RoundButton(icon: "xmark", name: "Close", action: hide)
        }
    }

    // The model it uses now. A click offers the others.
    private var modelMenu: some View {
        Menu {
            ForEach(model.choices) { choice in
                let here = model.models.contains(choice.id)
                Button {
                    if here { model.use(choice.id) } else { model.page = .settings }
                } label: {
                    Text("\(model.modelName == choice.id ? "✓ " : "")\(choice.name)  (\(choice.id))\(here ? "" : ", not downloaded")")
                }
            }
            Divider()
            Button("About these models…") { model.page = .settings }
        } label: {
            Text(model.choices.first { $0.id == model.modelName }?.name ?? "Model")
                .font(.system(.caption, design: .rounded).weight(.semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(Look.card))
        .overlay(Capsule().strokeBorder(Look.line))
        .disabled(model.state == .working)
        .help("Which AI model it uses")
        .accessibilityLabel("AI model")
    }

    private var subtitle: String {
        if model.page == .setup, model.downloading { return "Downloading the AI…" }
        if model.mood == .asking { return "Waiting for your OK" }
        if !model.status.isEmpty { return model.status }
        switch model.mood {
        case .speaking: return "Speaking…"
        default: return model.setup.ai == .checking ? "Getting ready…" : "Ready"
        }
    }

    private var inputBar: some View {
        HStack(spacing: 6) {
            // While you talk, your words are shown above.
            TextField(model.state == .listening ? "Listening…" : "Ask, or tell me what to do",
                text: model.state == .listening ? .constant("") : $model.input)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .rounded))
                .onSubmit { model.type() }
                .padding(.leading, 14)
            if model.mood == .idle, !model.input.isEmpty {
                RoundButton(icon: "arrow.up", name: "Send", strong: true) { model.type() }
            } else if model.mood == .idle {
                RoundButton(icon: "mic.fill", name: "Speak", strong: true) { model.converse() }
            } else {
                RoundButton(icon: "stop.fill", name: "Stop", strong: true) { model.end() }
            }
        }
        .padding(5)
        .background(Capsule().fill(Look.card))
        .overlay(Capsule().strokeBorder(model.input.isEmpty ? Look.line : Look.accent.opacity(0.55)))
    }
}

struct ListeningView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 14) {
            Bars(mood: model.mood, sound: model.sound, count: 33, color: Look.accent)
                .frame(height: 74)
            Text(words)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundColor(model.state == .listening && model.input.isEmpty ? .secondary : .primary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
    }

    // What you say, and then the answer.
    private var words: String {
        if model.state == .listening { return model.input.isEmpty ? "Say what you want" : model.input }
        return model.lines.last?.text ?? ""
    }
}

struct ChatView: View {
    @ObservedObject var model: Model

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.lines) { line in
                        HStack {
                            if line.mine { Spacer(minLength: 50) }
                            Text(line.text)
                                .font(.system(.body, design: .rounded))
                                .foregroundColor(line.mine ? .white : .primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(line.mine ? AnyShapeStyle(Look.deep) : AnyShapeStyle(Look.card))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(line.mine ? Color.white.opacity(0.14) : Look.line)))
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            if !line.mine { Spacer(minLength: 30) }
                        }
                        .id(line.id)
                    }
                }
            }
            .frame(maxHeight: 300)
            .onAppear { show(scroll) }
            .onChange(of: model.lines.count) { _ in show(scroll) }
        }
    }

    private func show(_ scroll: ScrollViewProxy) {
        if let last = model.lines.last { scroll.scrollTo(last.id, anchor: .bottom) }
    }
}

struct QuestionView: View {
    @ObservedObject var model: Model
    let question: Policy.Question
    let decide: (Answer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ScrollView {
                Text(question.text).font(.system(.body, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 130)
            HStack(spacing: 9) {
                if model.hearing {
                    Bars(mood: .listening, sound: model.sound, count: 9, color: Look.accent).frame(width: 54, height: 22)
                } else if Setup.voiceAllowed {
                    RoundButton(icon: "mic.fill", name: "Answer by voice") { model.hearAnswer() }
                }
                Text(model.hint).font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 7) {
                Button("Allow once") { decide(.once) }.buttonStyle(Pill(strong: true))
                if !question.always {
                    Button("Allow until done") { decide(.untilDone) }.buttonStyle(Pill())
                }
                Spacer()
                Button("Don't allow") { decide(.no) }.buttonStyle(Pill())
            }
        }
        .card(Look.amber.opacity(0.16))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Look.amber.opacity(0.7)))
    }
}

struct WelcomeView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What should I do?").font(.system(.title2, design: .rounded).weight(.semibold))
            ForEach(examples, id: \.1) { icon, example in
                Button {
                    model.input = example
                    model.type()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon).foregroundColor(Look.accent).frame(width: 20)
                        Text(example).font(.system(.body, design: .rounded))
                        Spacer()
                    }
                }
                .buttonStyle(RowButton())
            }
            HStack(spacing: 14) {
                hint("⌥ Space", "talk")
                hint("⇧⌥ Space", "open or close")
                hint("Esc", "stop")
            }
            .padding(.top, 4)
        }
    }

    private func hint(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(keys).font(.system(.caption, design: .rounded).weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.09)))
            Text(what).font(.caption).foregroundColor(.secondary)
        }
    }

    private var examples: [(String, String)] {
        model.connection.isReady
            ? [("macwindow", "What's in this window?"), ("folder", "Open my Downloads folder"), ("note.text", "Open Notes")]
            : [("note.text", "Open Notes"), ("calendar", "Open Calendar")]
    }
}

// One model: click to use it, or to download it first.
struct ModelRow: View {
    @ObservedObject var model: Model
    let choice: Choice

    private var here: Bool { model.models.contains(choice.id) }
    private var used: Bool { model.modelName == choice.id }
    private var loading: Bool { model.downloading && model.pulling == choice.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: used ? "checkmark.circle.fill" : "circle")
                .font(.title3).foregroundColor(used ? Look.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(choice.name).font(.system(.body, design: .rounded).weight(.semibold))
                    Text(choice.id).font(.caption).foregroundColor(.secondary)
                }
                Text(loading ? "Downloading: \(Int(model.downloaded * 100))%" : choice.about)
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if loading { ProgressView(value: model.downloaded).tint(Look.accent) }
            }
            Spacer(minLength: 4)
            if loading {
                Button("Pause") { model.stopDownload() }
            } else if !here {
                Button("Get \(choice.size)") { model.download(choice.id) }.disabled(model.downloading)
                    .help("Not on this Mac yet. Downloads it, then uses it.")
            } else if !used {
                Button("Use") { model.use(choice.id) }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(choice.name)\(used ? ", in use" : here ? "" : ", not downloaded")")
    }
}

struct SettingsView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                Label("AI model", systemImage: "cpu").font(.system(.headline, design: .rounded))
                ForEach(model.choices) { ModelRow(model: model, choice: $0) }
                note("All of these are open models and run on this Mac. Nothing on your screen is sent to an AI service.")
            }
            .card()
            VStack(alignment: .leading, spacing: 9) {
                Label("Voice", systemImage: "waveform").font(.system(.headline, design: .rounded))
                Picker("I speak", selection: $model.language) {
                    Text("English (India)").tag("en-IN")
                    Text("English (US)").tag("en-US")
                    Text("Hindi").tag("hi-IN")
                }
                Toggle("Wait for “Hey Cue”", isOn: $model.wakes).tint(Look.accent)
                Text(model.wakeTrouble.isEmpty ? "It listens on this Mac only and keeps nothing until you say it. macOS shows the orange microphone dot." : model.wakeTrouble)
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Speak answers aloud", isOn: $model.speaks).tint(Look.accent)
                Toggle("Keep a small card on the screen when I close the window", isOn: $model.keepsCard)
                note(Listener.isPrivate(model.language)
                    ? "Speech becomes text on this Mac."
                    : "For this language, your speech goes to Apple to become text.")
            }
            .card()
            VStack(alignment: .leading, spacing: 9) {
                Label("Skills and connectors", systemImage: "puzzlepiece.extension").font(.system(.headline, design: .rounded))
                Text("Skills: " + (model.skills.isEmpty ? "none" : model.skills.map(\.name).joined(separator: ", ")))
                    .font(.callout).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if !model.connectors.trouble.isEmpty { note(model.connectors.trouble) }
                ForEach(model.connectors.states, id: \.name) { one in
                    Text("\(one.name): " + (one.trouble.isEmpty ? "\(one.tools) tools" : one.trouble)).font(.callout).lineLimit(3)
                }
                HStack {
                    Button("Open skills folder") { model.openSkills() }
                    Button("Edit connectors") { model.openConnectors() }
                    Button("Reload") { model.loadSkills(); model.loadConnectors(again: true) }
                }
                note("Only add what you trust. A connector is a program that runs with your rights, and it can use the internet.")
            }
            .card()
            HStack {
                Button("Reset this session") { model.forget() }
                Button("Setup…") { model.page = .setup; model.refresh() }
                Spacer()
                Button("Done") { model.page = .chat; model.refresh() }.buttonStyle(Pill(strong: true))
            }
        }
        .buttonStyle(Pill())
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// It takes the keyboard without making the app you work in lose its place.
final class Bar: NSPanel {
    var takesKeyboard = true
    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }
    // Esc and Command+W hide it. A window without a title bar needs to be told.
    var escape: () -> Void = {}
    var hide: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { escape() }
    override func performClose(_ sender: Any?) { hide() }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(performClose(_:)) || super.validateMenuItem(item)
    }
}

private var shortcutPressed: (UInt32) -> Void = { _ in }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = Model()
    private var bar: Bar!
    private var card: Bar!
    private var cardSpot: NSPoint?  // Its bottom right corner, after you moved it.
    private var fromCard = false  // A question opened the window.
    private var item: NSStatusItem!
    private let menu = NSMenu()
    private var corner = NSPoint.zero  // Top left. It grows down from there.
    private var escape: EventHotKeyRef?
    private var timer: Timer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The app you came from, before this one takes its place.
        model.hands.use(NSWorkspace.shared.frontmostApplication)
        NSApp.mainMenu = mainMenu()
    }

    // A click on the Dock icon brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showBar()
        return false
    }

    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ entries: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in entries {
                menu.addItem(NSMenuItem(title: name, action: action, keyEquivalent: key))
            }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        add("Cue", [
            ("About Cue", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            ("Settings…", #selector(showSettings), ","),
            ("Setup…", #selector(showSetup), ""),
            ("Hide Cue", #selector(NSApplication.hide(_:)), "h"),
            ("Quit Cue", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Edit", [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Window", [
            ("Show Cue", #selector(showBar), "0"),
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        return main
    }

    @objc private func showSettings() {
        model.page = .settings
        showBar()
    }

    @objc private func showSetup() {
        model.page = .setup
        model.refresh()
        showBar()
    }

    // A see-through panel with round corners that never takes you out of your app.
    private func panel<Content: View>(_ view: Content, _ title: String) -> Bar {
        let panel = Bar(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = NSHostingController(
            rootView: view
                .background(Look.wash)
                .background(Glass())
                .clipShape(RoundedRectangle(cornerRadius: Look.corner, style: .circular))
                .overlay(RoundedRectangle(cornerRadius: Look.corner, style: .circular)
                    .strokeBorder(Look.line)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .utilityWindow
        return panel
    }

    private func menuIcon() -> NSImage? {
        let drawing = ImageRenderer(content: Logo(plain: true).frame(width: 18, height: 18))
        drawing.scale = 2
        let image = drawing.nsImage
        image?.isTemplate = true  // macOS colors it to fit the menu bar.
        image?.accessibilityDescription = "Cue"
        return image
    }

    func applicationWillTerminate(_ notification: Notification) {
        Quiet.shared.letAllGo()
        // Its connectors end with it: macOS closes their input.
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Quiet.repair()
        bar = panel(BarView(model: model, hide: { [weak self] in self?.hideBar() }), "Cue")
        card = panel(CardView(model: model, open: { [weak self] in self?.showBar() }), "Cue card")
        card.takesKeyboard = false
        card.delegate = self
        bar.hide = { [weak self] in self?.hideBar() }
        bar.escape = { [weak self] in
            guard let self = self else { return }
            if self.model.mood == .idle { self.hideBar() } else { self.model.end() }
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = menuIcon()
        // A click shows or hides it. A right click opens the menu.
        item.button?.target = self
        item.button?.action = #selector(iconClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "Cue"
        for (title, action) in [
            ("Open or close (Shift+Option+Space)", #selector(toggle)), ("Talk (Option+Space)", #selector(talk)),
            ("Wait for “Hey Cue”", #selector(toggleWake)),
            ("Setup…", #selector(showSetup)), ("Quit", #selector(quit)),
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }

        // The app you used last is the one to work in.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)

        model.hands.willAct = { [weak self] in self?.giveKeyboardBack() }
        model.needsClick = { [weak self] in
            guard let self = self else { return }
            // The whole question has to be readable, so the window opens for it.
            self.fromCard = self.card.isVisible
            self.card.orderOut(nil)
            self.bar.takesKeyboard = true
            self.place()
            self.bar.orderFrontRegardless()
        }
        model.isSeen = { [weak self] in self.map { $0.bar.isVisible || $0.card.isVisible } ?? false }
        model.called = { [weak self] in
            guard let self = self, !self.bar.isVisible, !self.card.isVisible else { return }
            self.placeCard(on: NSScreen.main)
            self.card.orderFrontRegardless()
        }
        model.answered = { [weak self] in
            guard let self = self, self.fromCard else { return }
            self.fromCard = false
            self.hideBar()
        }
        var aside: [NSWindow] = []
        model.hands.stepAside = { [weak self] away in
            guard let self = self else { return }
            if away {
                aside = [self.bar, self.card].filter { $0.isVisible }
                aside.forEach { $0.orderOut(nil) }
            } else {
                aside.forEach { $0.orderFrontRegardless() }
                aside = []
            }
        }
        model.busy = { [weak self] busy in self?.watchEscape(busy) }

        shortcutPressed = { [weak self] id in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch id {
                    case 2: self?.model.end()
                    case 3: self?.toggle()
                    default: self?.talk()
                    }
                }
            }
        }
        listenForShortcuts()
        if register(49, UInt32(optionKey), 1) == nil {
            model.status = "Another app uses Option+Space. Use the menu bar icon."
        }
        _ = register(49, UInt32(optionKey | shiftKey), 3)
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.watch() }
        }
        corner = NSPointFromString(UserDefaults.standard.string(forKey: "corner") ?? "")
        bar.delegate = self
        showBar()
        model.begin()
    }

    @objc private func showBar() {
        bar.takesKeyboard = true
        place()
        card.orderOut(nil)
        bar.makeKeyAndOrderFront(nil)
    }

    @objc private func toggle() {
        if bar.isVisible { hideBar() } else { showBar() }
    }

    // The window closes, and the card takes its place. Without the card, work goes
    // on, but it never listens while you can't see it.
    private func hideBar() {
        let screen = bar.screen ?? NSScreen.main
        bar.orderOut(nil)
        if model.keepsCard, model.question == nil {
            placeCard(on: screen)
            card.orderFrontRegardless()
        } else {
            if model.state == .listening { model.end() }
            model.conversing = false
            if model.question != nil { model.stopHearing() }
        }
    }

    // At the bottom right, or where you put it. It grows up from there.
    private func placeCard(on screen: NSScreen?) {
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        var spot = cardSpot ?? NSPoint(x: area.maxX - 18, y: area.minY + 18)
        if !area.insetBy(dx: -1, dy: -1).contains(spot) { spot = NSPoint(x: area.maxX - 18, y: area.minY + 18) }
        let size = card.frame.size
        let origin = NSPoint(
            x: max(area.minX, spot.x - size.width), y: max(area.minY, min(spot.y, area.maxY - size.height)))
        if origin != card.frame.origin { card.setFrameOrigin(origin) }
        card.invalidateShadow()
    }

    @objc private func toggleWake() { model.wakes.toggle() }

    @objc private func iconClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else { return toggle() }
        menu.items.first { $0.action == #selector(toggleWake) }?.state = model.wakes ? .on : .off
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    // Where you left it, but always whole and on a screen that's there.
    private func place() {
        let visible = NSScreen.screens.map(\.visibleFrame)
        let probe = NSRect(x: corner.x + 100, y: corner.y - 40, width: 20, height: 20)
        guard let screen = visible.first(where: { $0.intersects(probe) }) ?? NSScreen.main?.visibleFrame else { return }
        if !screen.intersects(probe) || corner == .zero {
            corner = NSPoint(x: screen.midX - bar.frame.width / 2, y: screen.maxY - 60)
        }
        var top = corner
        top.x = min(max(top.x, screen.minX), screen.maxX - bar.frame.width)
        top.y = min(max(top.y, screen.minY + bar.frame.height), screen.maxY)
        if top != NSPoint(x: bar.frame.minX, y: bar.frame.maxY) { bar.setFrameTopLeftPoint(top) }
        bar.invalidateShadow()
    }

    func windowDidResize(_ notification: Notification) {
        if notification.object as? NSWindow === card { placeCard(on: card.screen) } else { place() }
    }

    // Only a drag by you changes its place.
    func windowDidMove(_ notification: Notification) {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return }
        if notification.object as? NSWindow === card {
            cardSpot = NSPoint(x: card.frame.maxX, y: card.frame.minY)
            return
        }
        guard bar.isVisible else { return }
        corner = NSPoint(x: bar.frame.minX, y: bar.frame.maxY)
        UserDefaults.standard.set(NSStringFromPoint(corner), forKey: "corner")
    }

    @objc private func talk() {
        if model.question != nil {
            showBar()
            model.muted = false
            return model.hearAnswer()
        }
        if model.state != .idle { return model.end() }
        // Talking happens in the small card. The window is for typing and reading.
        if model.keepsCard, model.page != .setup {
            if bar.isVisible { hideBar() } else if !card.isVisible { placeCard(on: NSScreen.main); card.orderFrontRegardless() }
        } else { showBar() }
        model.converse()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func appChanged(_ note: Notification) {
        // While it works, it decides itself where to go.
        guard model.state != .working else { return }
        model.hands.use(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    private func giveKeyboardBack() {
        guard bar.isKeyWindow || bar.takesKeyboard else { return }
        bar.takesKeyboard = false
        guard bar.isVisible else { return }
        bar.orderOut(nil)
        bar.orderFrontRegardless()
    }

    // MARK: Shortcuts

    private func listenForShortcuts() {
        var kind = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            shortcutPressed(id.id)
            return noErr
        }, 1, &kind, nil, nil)
    }

    private func register(_ key: UInt32, _ modifiers: UInt32, _ id: UInt32) -> EventHotKeyRef? {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key, modifiers, EventHotKeyID(signature: 0x5341_4754, id: id),
            GetApplicationEventTarget(), 0, &reference)
        return status == noErr ? reference : nil
    }

    // Esc stops it from any app, but only while it works.
    private func watchEscape(_ on: Bool) {
        if let key = escape {
            UnregisterEventHotKey(key)
            escape = nil
        }
        if on { escape = register(53, 0, 2) } else { bar.takesKeyboard = true }
    }
}

@main enum Main {
    @MainActor private static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}
