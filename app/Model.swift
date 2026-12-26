// Connects the bar, the voice and the agent.
import AppKit
import Combine
import ApplicationServices
import SwiftUI

struct Line: Identifiable {
    let id = UUID()
    let mine: Bool
    let text: String
}

@MainActor final class Model: ObservableObject {
    enum State { case idle, listening, working }

    @Published var state = State.idle
    @Published var lines: [Line] = []
    @Published var input = ""
    @Published var status = ""
    @Published var question: Policy.Question?
    enum Page { case chat, setup, settings }
    @Published var page = Page.chat
    let setup = Setup()
    @Published var allowed = AXIsProcessTrusted()

    @Published var modelName: String { didSet { save("model", modelName) } }
    @Published var models: [String] = []
    @Published var language: String { didSet { save("language", language) } }
    @Published var keepsCard: Bool { didSet { UserDefaults.standard.set(!keepsCard, forKey: "noCard") } }
    // Waits for “Hey Cue”. Off until you turn it on.
    @Published var wakes: Bool { didSet { UserDefaults.standard.set(wakes, forKey: "wake"); wakeTrouble = ""; keepWaiting() } }
    @Published var wakeTrouble = ""
    @Published var speaks: Bool { didSet { UserDefaults.standard.set(!speaks, forKey: "quiet") } }

    let hands = MacHands()
    private lazy var agent: Agent = {
        let agent = Agent(hands: hands)
        agent.memory = Memory(Memory.standard)
        agent.skillList = { [weak self] in self?.skills ?? [] }
        agent.toolList = { [weak self] in self?.connectors.tools ?? [] }
        agent.callTool = { [weak self] tool, details in
            guard let self = self else { throw CancellationError() }
            return try await self.connectors.call(tool, details)
        }
        return agent
    }()

    // Yours are in ~/Library/Application Support/Cue: the folder skills, and connectors.json.
    @Published private(set) var skills: [Skill] = []
    let connectors = Connectors()
    static let folder = Memory.standard?.deletingLastPathComponent() ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Cue")
    private var stamp = Date.distantPast

    func loadSkills() { skills = Skills.load(Model.folder.appendingPathComponent("skills"), builtIn: Bundle.main.resourceURL?.appendingPathComponent("skills")) }

    // Starts them again only if the file has changed, or if you say so.
    func loadConnectors(again: Bool = false) {
        let file = Model.folder.appendingPathComponent("connectors.json")
        let now = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date) ?? .distantPast
        guard again || now != stamp else { return }
        stamp = now
        connectors.changed = { [weak self] in self?.objectWillChange.send() }
        Task { await connectors.load(file) }
    }

    func openSkills() {
        let folder = Model.folder.appendingPathComponent("skills")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    func openConnectors() {
        let file = Model.folder.appendingPathComponent("connectors.json")
        try? FileManager.default.createDirectory(at: Model.folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            try? Data("{\n  \"mcpServers\": {\n  }\n}\n".utf8).write(to: file)
            // It can hold keys. Nobody else on this Mac may read it.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }
    let sound = Sound()
    private lazy var listener = Listener(sound)
    private lazy var speaker = Speaker(sound)
    private let waker = Waker()
    var called: () -> Void = {}  // “Hey Cue”: show the card.
    @Published var talking = false  // It's speaking.
    var mood: Mood {
        question != nil ? .asking : state == .listening ? .listening
            : state == .working ? .working : talking ? .speaking : .idle
    }
    private var job: Task<Void, Never>?
    private var answer: CheckedContinuation<Answer, Never>?
    var busy: (Bool) -> Void = { _ in }
    var needsClick: () -> Void = {}
    var answered: () -> Void = {}
    var isSeen: () -> Bool = { true }  // It never listens while you can't see it.

    private var setupChanges: AnyCancellable?

    init() {
        let defaults = UserDefaults.standard
        modelName = defaults.string(forKey: "model") ?? Service.suggested
        language = defaults.string(forKey: "language") ?? "en-IN"
        speaks = !defaults.bool(forKey: "quiet")
        wakes = defaults.bool(forKey: "wake")
        keepsCard = !defaults.bool(forKey: "noCard")
        // What the setup finds out also shows outside of its own page.
        setupChanges = setup.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // At the start: open the setup if something is missing, else get the AI ready.
    func begin() {
        _ = hands.browsers()
        _ = hands.installedApps()
        loadSkills()
        loadConnectors()
        Task {
            await setup.check(connection)
            await useWhatIsThere()
            if !setup.isReady { page = .setup }
            warmUp()
        }
    }

    // Checks again. Needed after Ollama, a model or a permission was added.
    func refresh() {
        Task {
            await setup.check(connection)
            await useWhatIsThere()
            warmUp()
        }
    }

    // The picked model is missing, but another one that's known to work is here.
    private func useWhatIsThere() async {
        if let found = try? await connection.models(), found != models { models = found }
        guard setup.ai == .noModel, !downloading,
            let found = try? await connection.models(),
            let other = Service.choices.map(\.id).first(where: found.contains)
        else { return }
        modelName = other
        setup.ai = .ready
    }

    // Loads the model while you're still talking.
    private var lastWarm = Date.distantPast
    func warmUp() {
        guard setup.ai == .ready, !modelName.isEmpty, state != .working, Date().timeIntervalSince(lastWarm) > 60 else { return }
        lastWarm = Date()
        let connection = self.connection
        Task.detached { await connection.warmUp() }
    }

    // Called every two seconds.
    func watch() {
        checkChat()
        keepWaiting()
        let now = AXIsProcessTrusted()
        if allowed != now { allowed = now }
        if setup.accessibility != now { setup.accessibility = now }
        let voice = Setup.voiceAllowed
        if setup.microphone != voice { setup.microphone = voice }
    }

    private func save(_ name: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: name)
    }

    var connection: Connection { Connection(base: Service.base, model: modelName, key: "") }

    // MARK: “Hey Cue”

    // The microphone has one user at a time: this waits only while nothing else listens,
    // and never while Cue itself speaks.
    private var waitsNow: Bool {
        wakes && !muted && Setup.voiceAllowed && !talking && !hearing && question == nil && !scrolling && state != .listening
    }
    func keepWaiting() {
        waker.stopsToo = state == .working
        guard waitsNow else { if waker.isOn { waker.stop() }; return }
        guard !waker.isOn, wakeTrouble.isEmpty else { return }
        let on = waker.start(language: language) { [weak self] in
            MainActor.assumeIsolated { self?.called() }
        } woken: { [weak self] rest in
            MainActor.assumeIsolated {
                guard let self = self, self.waitsNow else { return }
                self.called()
                self.conversing = true
                if rest.isEmpty { return self.listen() }
                self.input = rest
                self.submit()
            }
        } stopped: { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, self.state == .working else { return }
                self.conversing = false
                self.stop()
                self.lines.append(Line(mine: false, text: "Stopped."))
            }
        }
        if !on, Waker.offline(language) == nil { wakeTrouble = "This Mac has no offline speech yet. Turn on Dictation in System Settings, under Keyboard, and choose English." }
    }

    // MARK: Talking

    // From the card, it's a conversation: after each answer it listens again, until
    // you say nothing or end it.
    @Published private var turns = Turns()
    var conversing: Bool { get { turns.on } set { turns.on = newValue } }
    @Published var muted = false

    func converse() {
        conversing = true
        muted = false
        listen()
    }

    func toggleMute() {
        muted.toggle()
        if muted {
            if hearing { stopHearing() }
            guard state == .listening else { return }
            listener.cancel()
            input = ""
            state = .idle
            status = ""
        } else {
            conversing = true
            if question != nil { hearAnswer() } else if mood == .idle { listen() }
        }
    }

    func end() {
        conversing = false
        muted = false
        input = ""
        agent.chat = nil
        stop()
    }

    func listen() {
        stop()
        waker.stop()
        muted = false
        warmUp()
        page = .chat
        input = ""
        state = .listening
        status = "Listening…"
        listener.names = names
        listener.start(language: language) { [weak self] text in
            MainActor.assumeIsolated { self?.input = text }
        } finished: { [weak self] result in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.state = .idle
                self.status = ""
                let music = self.listener.hadMusic
                switch result {
                case .success(let text):
                    self.input = text
                    switch self.turns.heard(text, music: music) {
                    case .act: self.submit()
                    case .again: if self.isSeen(), !self.muted { self.listen() }
                    case .rest: if !self.wakes { self.status = "I didn't hear anything." }
                    case .bye: self.input = ""
                    }
                    self.keepWaiting()
                case .failure(let error):
                    self.conversing = false
                    self.status = error.localizedDescription
                }
            }
        }
    }

    private var names: [String] {
        Array(Set((hands.browsers() + hands.players("any") + hands.messengers()).map(Dialog.short) + Known.sites.keys.map(\.capitalized) + ["Cue"]))
    }

    // Typed: then it answers, but doesn't start to listen.
    func type() {
        conversing = false
        submit()
    }

    private func reply(_ text: String, thenListen: Bool = false) {
        lines.append(Line(mine: false, text: text))
        waker.stop()
        guard speaks else {
            if conversing, !muted, isSeen() { listen() }
            return
        }
        talking = true
        speaker.say(text, language: language) { [weak self] in
            // A moment of silence, so it doesn't hear itself.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    guard let self = self, self.talking else { return }
                    self.talking = false
                    self.sound.quiet()
                    if !self.muted, self.isSeen(), thenListen || self.conversing { self.listen() }
                }
            }
        }
    }

    // MARK: While it scrolls, and while it waits for a reply

    private var scrolling = false

    // It says “tell me when to stop”, and then listens for just that.
    private func listenForStop(_ on: Bool) {
        scrolling = on
        waker.stop()
        listener.cancel()
        guard on else { return }
        guard speaks else { return hearStop() }
        speaker.say("Tell me when to stop.", language: "en-IN") { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { self?.hearStop() } }
        }
    }

    private func hearStop() {
        guard scrolling, state == .working, !muted, isSeen(), Setup.voiceAllowed else { return }
        listener.start(language: language) { [weak self] text in
            MainActor.assumeIsolated {
                guard let self = self, self.scrolling, Dialog.saysStop(text) else { return }
                self.agent.halted = true
                self.listener.cancel()
            }
        } finished: { [weak self] result in
            MainActor.assumeIsolated {
                if case .success(let text) = result, Dialog.saysStop(text) { self?.agent.halted = true }
            }
            // Something else was said, or nothing. Go on listening.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { self?.hearStop() } }
        }
    }

    private var checking = false

    // After you sent a message, it reads out what the other person writes back.
    private func checkChat() {
        guard agent.chat != nil, !checking, state == .idle, question == nil, !talking else { return }
        checking = true
        Task {
            defer { checking = false }
            guard let news = await agent.news() else { return }
            guard state == .idle, question == nil else { lines.append(Line(mine: false, text: news)); return }
            reply(news, thenListen: true)
        }
    }

    // MARK: Working

    func submit() {
        let request = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        page = .chat
        stop()
        input = ""
        if Turns.isBye(request) {
            conversing = false
            return
        }
        lines.append(Line(mine: true, text: request))
        defer { keepWaiting() }
        lines = Array(lines.suffix(40))
        state = .working
        status = "Working… Press Esc to stop."
        busy(true)

        let connection = self.connection
        agent.think = connection.isReady && setup.ai != .noOllama && setup.ai != .noModel
            ? { try await connection.think($0, without: $1) } : nil
        agent.fill = agent.think == nil ? nil : { try await connection.fill($0, $1) }
        loadSkills()
        loadConnectors()
        agent.maxItems = 80
        agent.maxHistory = 14_000
        agent.scrolling = { [weak self] on in self?.listenForStop(on) }
        agent.progress = { [weak self] text in self?.status = text }
        agent.approve = { [weak self] question in await self?.ask(question) ?? .no }
        job = Task {
            var ending: Ending?
            var problem: String?
            do { ending = try await agent.run(request) } catch {
                problem = error.localizedDescription
            }
            // Stop has already cleaned up, and a new request may be running.
            if Task.isCancelled { return }
            state = .idle
            status = ""
            busy(false)
            switch ending {
            case .finished(let text):
                // You want to hear the music now. “Hey Cue” is enough to go on.
                if agent.playing, wakes, turns.on { conversing = false }
                reply(text)
            case .question(let text): reply(text, thenListen: true)
            case nil: reply(problem ?? "Something went wrong.")
            }
        }
    }

    @Published var hearing = false  // Waiting for a spoken yes or no.
    @Published var hint = ""

    // Says what it's about to do, and waits for a yes: a click, or your voice.
    private func ask(_ asked: Policy.Question) async -> Answer {
        question = asked
        waker.stop()
        hint = ""
        needsClick()
        return await withCheckedContinuation {
            answer = $0
            let canHear = Setup.voiceAllowed && !muted
            sayThenHear(asked.spoken + (canHear ? "" : "Please click."), tries: 2)
        }
    }

    // It listens only after it has spoken, so it can't answer itself.
    private func sayThenHear(_ text: String, tries: Int) {
        guard speaks else { return hearAnswer(tries: tries) }
        talking = true
        speaker.say(text, language: "en-IN") { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    self?.talking = false
                    self?.hearAnswer(tries: tries)
                }
            }
        }
    }

    // A spoken yes is good for this one step. Silence is never a yes.
    func hearAnswer(tries: Int = 2) {
        guard let asked = question, !hearing, !muted, Setup.voiceAllowed else { return }
        speaker.stop()
        waker.stop()
        talking = false
        hearing = true
        hint = "Say yes or no, or click."
        listener.start(language: language) { _ in } finished: { [weak self] result in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.hearing = false
                guard self.question == asked else { return }
                switch result {
                case .success(let text) where !text.isEmpty:
                    switch Consent.answer(text) {
                    case true?: self.decide(.once)
                    case false?: self.decide(.no)
                    case nil:
                        self.hint = "I heard “\(text.prefix(60))”. Say yes or no, or click."
                        if tries > 1 { self.sayThenHear("Please say yes or no.", tries: tries - 1) }
                    }
                case .success: self.hint = "I'm waiting. Click, or press Option+Space to answer."
                case .failure(let error): self.hint = error.localizedDescription
                }
            }
        }
    }

    func stopHearing() {
        listener.cancel()
        speaker.stop()
        hearing = false
        talking = false
    }

    // From a click, or from a clear spoken answer.
    func decide(_ yes: Answer) {
        let asked = question != nil
        if asked { stopHearing() }
        question = nil
        if asked { answered() }
        answer?.resume(returning: yes)
        answer = nil
    }

    func stop() {
        job?.cancel()
        job = nil
        decide(.no)
        listener.cancel()
        speaker.stop()
        talking = false
        sound.quiet()
        state = .idle
        status = ""
        busy(false)
    }

    func forget() {
        stop()
        lines = []
        _ = agent.remember(.reset)
    }

    // MARK: Settings

    func loadModels() {
        let connection = self.connection
        status = "Checking…"
        Task {
            do {
                let found = try await connection.models()
                models = found
                setup.ai = found.contains(modelName) ? .ready : .noModel
                status = found.isEmpty ? "Ollama is running. Now download the model." : found.contains(modelName) ? "Connected and ready." : "Connected. Pick a model."
            } catch { status = error.localizedDescription }
        }
    }

    @Published var downloading = false
    @Published var downloaded = 0.0  // 0 to 1
    private var pull: Task<Void, Never>?

    // Ollama keeps what it has. The next download goes on from there.
    func stopDownload() { pull?.cancel() }

    @Published var pulling = ""  // The model that's coming in.

    // The models to pick from: the known ones, and any other you have yourself.
    var choices: [Choice] {
        Service.choices + ([modelName] + models).filter { name in
            !name.isEmpty && !Service.choices.contains { $0.id == name }
        }.reduce(into: [Choice]()) { list, name in
            if !list.contains(where: { $0.id == name }) {
                list.append(Choice(id: name, name: "Yours", size: "", about: "You added this one to Ollama. Not tested here."))
            }
        }
    }

    // Another model. It gets loaded now, so that your next request doesn't wait.
    func use(_ name: String) {
        guard name != modelName, state != .working else { return }
        let old = connection
        Task.detached { await old.unload() }
        modelName = name
        lastWarm = .distantPast
        status = ""
        refresh()
    }

    // Asks Ollama to get the model, and shows how far it is.
    func download(_ wanted: String? = nil) {
        struct Progress: Decodable {
            let status: String?
            let total: Double?
            let completed: Double?
            let error: String?
        }
        guard !downloading, let url = URL(string: "http://127.0.0.1:11434/api/pull") else { return }
        let name = wanted ?? (modelName.isEmpty ? Service.suggested : modelName)
        pulling = name
        downloading = true
        downloaded = 0
        status = "Starting the download…"
        pull = Task {
            defer { downloading = false }
            do {
                var request = URLRequest(url: url, timeoutInterval: 600)
                request.httpMethod = "POST"
                request.httpBody = try JSONEncoder().encode(["model": name])
                let (bytes, _) = try await URLSession.shared.bytes(for: request)
                for try await line in bytes.lines {
                    guard let now = try? JSONDecoder().decode(Progress.self, from: Data(line.utf8))
                    else { continue }
                    if let error = now.error { throw Problem(error) }
                    if let total = now.total, total > 0 {
                        downloaded = min(1, (now.completed ?? 0) / total)
                        let percent = Int(downloaded * 100)
                        let size = String(format: "%.1f", total / 1e9)
                        status = "Downloading \(name): \(percent)% of \(size) GB"
                    } else {
                        status = now.status ?? status
                    }
                }
                try Task.checkCancellation()
                modelName = name
                loadModels()
                await setup.check(connection)
                status = ""
                await setup.tryIt(connection)
            } catch let error as URLError where error.code == .cannotConnectToHost {
                status = "Ollama isn't running. Open the Ollama app and try again."
            } catch where Task.isCancelled {
                status = "Paused. Download goes on where it stopped."
            } catch {
                status = "The download stopped: \(error.localizedDescription) Try again to go on."
            }
        }
    }

    func askForAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        // macOS has two pages called Accessibility. This opens the right one.
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(page)
        }
    }
}
