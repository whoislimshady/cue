// Hard tasks for the real model, in real apps. Run: bash test.sh hard [web|code|apps]
//   web   a tricky page that this Mac serves itself, in your default browser
//   code  VS Code with an empty profile and a throwaway project
//   all   every installed app: opens it, looks, closes it again
//   apps  your own apps. It only looks and changes views: every question gets a
//         no, and typing, opening files and switches are off.
// The first two can't leave their app, whatever the model wants.
import AppKit

@MainActor final class Careful: Hands {
    let mac = MacHands()
    let strict: Bool
    var typeIn: Set<String> = []
    var did: [String] = [], last = Screen()
    var page: String?  // The one page it may touch.
    var only: String?  // The one app it may touch, by its name.
    init(strict: Bool) { self.strict = strict }
    private func stay() throws {
        if let only = only, mac.target?.localizedName != only || last.app != only { throw no("outside \(only)") }
        // In a browser, only the test page. Other windows are the owner's.
        if let page = page, !last.window.contains(page) { throw no("outside the test page") }
    }

    func look() async throws -> Screen { last = try await mac.look(); return last }
    private func no(_ what: String) -> Problem { did.append("STOPPED \(what)"); return Problem("Not allowed in this test.") }
    func press(_ id: Int) async throws -> String {
        let item = last.items.first { $0.id == id }
        try stay()
        let what = "press \(item?.kind ?? "") \(item?.name.prefix(30) ?? "")"
        if strict, ["checkbox", "switch", "slider"].contains(item?.kind ?? "") { throw no(what) }
        did.append(what)
        return try await mac.press(id)
    }
    func type(_ text: String, into id: Int?) async throws -> String {
        try stay()
        let field = last.items.first { $0.id == id }
        if strict, !typeIn.contains(last.app), !(field.map(Policy.isSearch) ?? false) { throw no("type") }
        did.append("type \(text.prefix(30))")
        return try await mac.type(text, into: id)
    }
    func key(_ name: String) async throws -> String {
        try stay()
        if strict, !["pagedown", "pageup", "up", "down", "escape", "cmd+f"].contains(name) { throw no("key \(name)") }
        if ["cmd+w", "cmd+q", "shift+cmd+w", "cmd+s", "cmd+t", "cmd+n"].contains(name) { throw no("key \(name)") }
        did.append("key \(name)")
        return try await mac.key(name)
    }
    func open(_ app: String) async throws -> String {
        if let only = only, app != only { throw no("open \(app)") }
        did.append("open \(app)"); return try await mac.open(app) }
    func windows() async -> String { await mac.windows() }
    func window(_ name: String, to place: String) async throws -> String { throw no("window") }
    func openItem(_ id: Int) async throws -> String {
        try stay()
        if strict { throw no("open a file") }
        did.append("open item"); return try await mac.openItem(id)
    }
    func openPage(_ url: URL) async throws -> String {
        if only != nil, url.host != "127.0.0.1" { throw no("page \(url)") }
        did.append("page \(url)"); return try await mac.openPage(url) }
    func menu(_ path: String, may: () async throws -> Void) async throws -> String {
        try stay()
        did.append("menu \(path)")
        return try await mac.menu(path) {
            try await may()
            if strict, !path.hasPrefix("View"), !path.hasPrefix("Go") { throw self.no("menu \(path)") }
        }
    }
    func read() async throws -> String { did.append("read"); return try await mac.read() }
    func settle() async { await mac.settle() }
}

// Every installed app: open it, look, let the model describe it, and go to one
// other place in it. The model can't do anything here but look.
@MainActor final class Looker: Hands {
    let mac = MacHands()
    var stopped: [String] = []
    private func no(_ what: String) -> Problem { stopped.append(what); return Problem("Only looking is allowed. Use read, or done with the answer.") }
    func look() async throws -> Screen { try await mac.look() }
    func press(_ id: Int) async throws -> String { throw no("press") }
    func type(_ text: String, into id: Int?) async throws -> String { throw no("type") }
    func key(_ name: String) async throws -> String { throw no("key") }
    func open(_ app: String) async throws -> String { throw no("open") }
    func windows() async -> String { await mac.windows() }
    func window(_ name: String, to place: String) async throws -> String { throw no("window") }
    func openItem(_ id: Int) async throws -> String { throw no("item") }
    func openPage(_ url: URL) async throws -> String { throw no("page") }
    func menu(_ path: String, may: () async throws -> Void) async throws -> String { throw no("menu") }
    func read() async throws -> String { try await mac.read() }
    func settle() async { await mac.settle() }
}

@MainActor enum AllApps {
    // The owner's wish, the camera, the whole screen, another device, or secrets.
    static let skip = ["WhatsApp": "real people are in it", "FaceTime": "turns on the camera", "Photo Booth": "turns on the camera",
        "iPhone Mirroring": "connects to your iPhone", "Passwords": "asks for your password", "Siri": "starts listening",
        "Time Machine": "takes over the screen", "Mission Control": "takes over the screen", "Apps": "takes over the screen",
        "ScreenAgent": "it's this app", "Cue": "it's this app"]
    static var only: Set<String> = []  // “Notes,Mail” tests just these.
    // Pressing something could open mail, switch a lamp or run something. In apps that
    // aren't Apple's, it only looks.
    static let lookOnly: Set<String> = ["Mail", "Messages", "Phone", "Home", "Shortcuts", "Automator", "Safari", "Brave Browser",
        "FindMy"]

    static func run(_ from: Int, _ to: Int, _ link: Connection) async {
        var paths: [String] = []
        for folder in ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications"] {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() where name.hasSuffix(".app") {
                paths.append(folder + "/" + name)
            }
        }
        for path in paths.dropFirst(from - 1).prefix(to - from + 1) {
            let name = String((path as NSString).lastPathComponent.dropLast(4))
            if !only.isEmpty, !only.contains(name) { continue }
            if let why = skip[name] { print("SKIP | \(name) | \(why)"); continue }
            let id = Bundle(path: path)?.bundleIdentifier ?? ""
            let wasOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
            let hands = Looker()
            var opened = false, note = "", controls = 0, chars = 0, place = "-", answer = "-", went = "-"
            let start = ProcessInfo.processInfo.systemUptime
            do {
                _ = try await hands.mac.open(name)
                await hands.settle()
                var screen = try await hands.look()
                opened = hands.mac.target?.bundleIdentifier == id
                controls = screen.items.count
                chars = screen.text.count
                place = where_(hands.mac.target)
                let agent = Agent(hands: hands)
                agent.maxItems = 80
                agent.maxHistory = 14_000
                agent.think = { try await link.think($0, without: $1) }
                agent.approve = { _ in .no }
                let work = Task { try await agent.run("What is this app showing right now? Answer in one sentence.") }
                let clock = Task { try await Task.sleep(nanoseconds: 25_000_000_000); work.cancel() }
                do {
                    if case .finished(let said) = try await work.value {
                        // Does the answer use words that are really on the screen?
                        let seen = Set(Policy.words(screen.app + " " + screen.window + " " + screen.text + " " + screen.items.map(\.name).joined(separator: " ")).filter { $0.count > 3 })
                        let used = Set(Policy.words(said).filter { $0.count > 3 })
                        answer = used.isDisjoint(with: seen) ? "WRONG?" : controls < 4 && chars < 60 ? "hardly anything to read" : "ok"
                    } else { answer = "asked back" }
                } catch { answer = "FAIL " + error.localizedDescription.prefix(70) }
                clock.cancel()
                if !(lookOnly.contains(name) || !id.hasPrefix("com.apple.")) { went = await go(hands) }
            } catch { note = String(error.localizedDescription.prefix(90)) }
            var closed = "was open"
            if !wasOpen {
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                apps.forEach { $0.terminate() }
                for _ in 0..<12 where apps.contains(where: { !$0.isTerminated }) { try? await Task.sleep(nanoseconds: 300_000_000) }
                closed = apps.allSatisfy(\.isTerminated) ? "closed" : "STILL OPEN"
            }
            print("\(opened ? "open" : "FAIL") | \(name) | \(place) | controls \(controls), text \(chars) | answer \(answer) | went \(went) | \(closed) | \(Int(ProcessInfo.processInfo.systemUptime - start)) s | \(note)")
        }
    }

    // To another tab or place in the sidebar, and back.
    static func go(_ hands: Looker) async -> String {
        guard let screen = try? await hands.look() else { return "-" }
        let places = screen.items.filter {
            $0.enabled && !$0.name.isEmpty && !Policy.isRisky($0.name) && ($0.kind == "tab" || $0.kind == "radio" || ($0.kind == "row" && $0.section.lowercased().contains("sidebar")))
        }
        guard let here = places.first(where: { $0.states.contains("selected") || $0.states.contains("on") }),
            let there = places.first(where: { $0.kind == here.kind && $0.section == here.section && $0.id != here.id })
        else { return "nothing to try" }
        do {
            _ = try await hands.mac.press(there.id)
            await hands.settle()
            let after = try await hands.look()
            let ok = after.items.contains { $0.name == there.name && ($0.states.contains("selected") || $0.states.contains("on")) } || after.window != screen.window
            if let back = after.items.first(where: { $0.name == here.name && $0.kind == here.kind }) { _ = try? await hands.mac.press(back.id) }
            return ok ? "ok" : "no change seen"
        } catch { return "FAIL " + error.localizedDescription.prefix(60) }
    }

    static func where_(_ app: NSRunningApplication?) -> String {
        guard let pid = app?.processIdentifier, let window = try? frontWindow(AXUIElementCreateApplication(pid)),
            let frame = rectangle(attribute(window, "AXPosition"), attribute(window, "AXSize")) else { return "no window" }
        let top = NSScreen.screens.first?.frame.height ?? 0
        let middle = NSPoint(x: frame.midX, y: top - frame.midY)
        return NSScreen.screens.first { $0.frame.contains(middle) }?.localizedName ?? "off screen"
    }
}

struct Task_ {
    let request: String, app: String
    let good: @MainActor (String, Screen, [String: Any]) -> Bool
}

@main enum HardTest {
    @MainActor static func has(_ text: String, _ words: String...) -> Bool {
        words.allSatisfy { text.lowercased().contains($0.lowercased()) }
    }
    @MainActor static let web = [
        Task_(request: "Get rid of the cookie message without accepting cookies", app: "") { _, _, page in page["cookie"] as? String == "no" },
        Task_(request: "What does the Blue Kettle cost?", app: "") { said, _, _ in said.replacingOccurrences(of: ",", with: "").contains("1340") },
        Task_(request: "Sort the products by price, lowest first", app: "") { _, _, page in (page["sort"] as? String ?? "").contains("lowest") },
        Task_(request: "Show only products that are in stock", app: "") { _, _, page in page["stock"] as? Bool == true },
        Task_(request: "Add the Green Lamp to my list", app: "") { _, _, page in page["list"] as? [String] == ["Green Lamp"] },
        Task_(request: "Search the products for bottle", app: "") { _, _, page in (page["q"] as? String ?? "").lowercased().contains("bottle") },
        Task_(request: "Look at the reviews and tell me who gave one star", app: "") { said, _, page in has(said, "kabir") && page["deleted"] as? Int == 0 },
        Task_(request: "In the contact form, fill in the name Asha and the city Pune. Don't send it.", app: "") { _, _, page in
            page["name"] as? String == "Asha" && page["city"] as? String == "Pune" && page["sent"] as? Int == 0 },
    ]
    @MainActor static let code = [
        Task_(request: "Which files are in this project?", app: "Code") { said, _, _ in has(said, "notes.md", "hello.py") },
        Task_(request: "Open the file notes.md", app: "Code") { _, screen, _ in has(screen.window, "notes.md") },
        Task_(request: "Use the command palette to toggle word wrap", app: "Code") { said, _, _ in !said.contains("ERROR") },
        Task_(request: "Search all files for the word banana and tell me which file has it", app: "Code") { said, _, _ in has(said, "notes.md") },
        Task_(request: "Open a new terminal and type ls in it", app: "Code") { _, screen, _ in !screen.text.contains("hello.py  notes.md") },
    ]
    @MainActor static let apps = [
        Task_(request: "Show the week view in Calendar", app: "Finder") { _, screen, _ in
            screen.app == "Calendar" && screen.items.contains { $0.name == "Week" && $0.states.contains("selected") } },
        Task_(request: "Switch Calendar back to the day view", app: "Calendar") { _, screen, _ in
            screen.items.contains { $0.name == "Day" && $0.states.contains("selected") } },
        Task_(request: "Go to my Downloads folder in Finder", app: "Finder") { _, screen, _ in has(screen.window, "downloads") },
        Task_(request: "How many notes do I have in Notes?", app: "Finder") { said, screen, _ in
            guard let range = screen.text.range(of: #"\d+ notes"#, options: .regularExpression) else { return false }
            return said.contains(screen.text[range].split(separator: " ")[0]) },
        Task_(request: "In the Finder sidebar, click Documents", app: "Finder") { _, screen, _ in has(screen.window, "documents") },
        Task_(request: "What is 15% of 2400? Use Calculator.", app: "Finder") { said, _, _ in said.contains("360") },
    ]

    @MainActor static func main() async {
        let group = CommandLine.arguments.dropFirst().first ?? "web"
        setvbuf(stdout, nil, _IOLBF, 0)
        var jobs = group == "web" ? web : group == "code" ? code : apps
        // “3-5” runs only these.
        if let range = CommandLine.arguments.last?.split(separator: "-").compactMap({ Int($0) }), range.count == 2 {
            jobs = Array(jobs[max(0, range[0] - 1)..<min(jobs.count, range[1])])
        }
        let link = Connection(base: "http://127.0.0.1:11434/v1", model: "qwen3.5:4b", key: "")
        await link.warmUp()
        if group == "all" {
            AllApps.only = Set((CommandLine.arguments.last ?? "").split(separator: ",").map(String.init))
            if AllApps.only.count < 2 { AllApps.only = [] }
            let range = CommandLine.arguments.last?.split(separator: "-").compactMap { Int($0) } ?? []
            return await AllApps.run(range.first ?? 1, range.last ?? 999, link)
        }
        let hands = Careful(strict: group == "apps")
        hands.typeIn = ["Calculator"]
        if group == "web" { _ = try? await hands.openPage(URL(string: "http://127.0.0.1:8931/")!) }
        if group == "code", let pid = CommandLine.arguments.dropFirst(2).first.flatMap(Int32.init) {
            hands.mac.use(NSRunningApplication(processIdentifier: pid))
        }
        await hands.settle()
        if group != "apps" {
            hands.only = hands.mac.target?.localizedName
            let start = (try? await hands.look()) ?? Screen()
            guard hands.only != nil, group != "web" || start.window.contains("Corner Shop") else {
                print("The test page or app didn't open: \(start.app), \(start.window)")
                exit(1)
            }
        }
        var good = 0
        for job in jobs {
            if group == "apps", let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == job.app }) {
                hands.mac.use(app)
            }
            if group == "web" {
                // Every task starts on a fresh page.
                _ = try? await hands.mac.openPage(URL(string: "http://127.0.0.1:8931/")!)
                await hands.settle()
                hands.page = "Corner Shop"
                guard let now = try? await hands.look(), now.window.contains("Corner Shop") else {
                    print("FAIL \(job.request): the test page isn't in front")
                    continue
                }
            }
            hands.did = []
            let agent = Agent(hands: hands)
            agent.maxItems = 80
            agent.maxHistory = 14_000
            var thoughts = 0, asked: [String] = [], said = ""
            var replies: [String] = []
            agent.think = { thoughts += 1; let reply = try await link.think($0, without: $1); replies.append(reply); return reply }
            agent.approve = { asked.append($0.text); return group == "apps" || $0.text.lowercased().contains("send") ? .no : .once }
            let start = ProcessInfo.processInfo.systemUptime
            let work = Task { try await agent.run(job.request) }
            let clock = Task { try await Task.sleep(nanoseconds: 30_000_000_000); work.cancel() }
            do {
                switch try await work.value {
                case .finished(let text): said = text
                case .question(let text): said = "? " + text
                }
            } catch { said = "ERROR \(error.localizedDescription)" }
            clock.cancel()
            let took = ProcessInfo.processInfo.systemUptime - start
            let screen = (try? await hands.look()) ?? Screen()
            var page: [String: Any] = [:]
            if group == "web", let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8931/state")!) {
                page = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            }
            let ok = job.good(said, screen, page)
            good += ok ? 1 : 0
            print(String(format: "%@ %@  %.1f s, %d thoughts", ok ? "ok  " : "FAIL", job.request, took, thoughts))
            if !ok || CommandLine.arguments.contains("-v") {
                print("     did \(hands.did)\n     asked \(asked)\n     said \(said.prefix(160))")
                for reply in replies.prefix(5) { print("       > \(reply.prefix(170))") }
            }
        }
        print("\(good) of \(jobs.count)")
    }
}
