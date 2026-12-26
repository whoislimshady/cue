// Carries out the steps on this Mac.
import AppKit
import ApplicationServices

@MainActor final class MacHands: Hands {
    private(set) var target: NSRunningApplication?
    private var controls: [Control] = []
    var lastWindow: (window: OpenWindow, frame: CGRect)?  // For “undo that”.
    // Gives the keyboard back to the app before anything is pressed or typed.
    var willAct: () -> Void = {}

    func use(_ app: NSRunningApplication?) {
        guard let app = app, app.processIdentifier != getpid(),
            app.activationPolicy == .regular
        else { return }
        target = app
        controls = []
    }

    func current() throws -> NSRunningApplication {
        guard AXIsProcessTrusted() else {
            throw Problem("Turn on Accessibility for Cue in Settings first.")
        }
        guard let app = target, !app.isTerminated else { throw Problem("Open an app first.") }
        if Policy.blocked.contains(app.bundleIdentifier ?? "") {
            throw Problem("I don't control \(app.localizedName ?? "that app"), to keep you safe.")
        }
        return app
    }

    // Reading a big window takes a moment. Don't hold up the bar meanwhile.
    func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        do { return try await Task.detached(operation: work).value } catch let failure as Failure {
            throw Problem(failure.message)
        }
    }

    // Its own window can lie over what it has to click. Then it steps aside for that.
    var stepAside: (Bool) -> Void = { _ in }
    private func clicking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        do { return try await background(work) } catch let problem as Problem
            where problem.message.hasPrefix("Something else is on top")
        {
            stepAside(true)
            defer { stepAside(false) }
            try await Task.sleep(nanoseconds: 200_000_000)
            return try await background(work)
        }
    }

    private var recent: (scan: Scan, pid: pid_t, at: TimeInterval)?
    private var before = ""  // What the screen looked like before the last step.
    private var menus: (pid: pid_t, titles: [String])?

    private static var time: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func look() async throws -> Screen {
        let app = try current()
        let pid = app.processIdentifier
        let result: Scan
        // Settling has just looked. Looking again would only cost time.
        if let last = recent, last.pid == pid, MacHands.time - last.at < 0.5 {
            result = last.scan
        } else {
            result = try await firstScan(pid)
        }
        recent = nil
        before = result.fingerprint
        controls = result.controls
        if menus?.pid != pid {
            menus = (pid, (try? await background { menuTitles(pid) }) ?? [])
        }
        let open = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid()
                && !Policy.blocked.contains($0.bundleIdentifier ?? "")
        }.compactMap(\.localizedName)
        return Screen(
            app: app.localizedName ?? "App", bundle: app.bundleIdentifier ?? "",
            window: result.title, partial: result.partial, more: result.more,
            items: result.controls.enumerated().map { index, control in
                Item(
                    id: index + 1, kind: kinds[control.role] ?? control.role, name: control.name,
                    enabled: control.enabled, value: control.value, states: control.states,
                    section: control.path.last.map {
                        String($0.split(separator: ":", maxSplits: 1).last ?? "")
                    } ?? "",
                    isSearch: control.isSearch)
            },
            text: result.text, menus: menus?.titles ?? [], openApps: open,
            pageMissing: Known.browserIDs.contains(app.bundleIdentifier ?? "") && !result.hasPage)
    }

    // Browsers and Electron apps need a moment to start sharing their content.
    private func firstScan(_ pid: pid_t) async throws -> Scan {
        if let app = target, try await background({ isElsewhere(pid) }) {
            try? await bringForward(app)
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        var result = try await background { try scan(pid) }
        guard woken.insert(pid).inserted else { return result }
        for _ in 0..<5 where result.controls.count < 3 || isChromium(pid) {
            try await Task.sleep(nanoseconds: 200_000_000)
            let next = try await background { try scan(pid) }
            let same = next.controls.count == result.controls.count
            result = next
            if same && result.controls.count >= 3 { break }
        }
        return result
    }
    private var woken: Set<pid_t> = []

    func press(_ id: Int) async throws -> String {
        let app = try current()
        guard controls.indices.contains(id - 1) else {
            throw Problem("That list is out of date.")
        }
        let control = controls[id - 1]
        let pid = app.processIdentifier
        willAct()
        let done = try await clicking { try Shared.pressControl(control, pid) }
        let name = done.name.isEmpty ? "the control" : done.name
        return done.confirmed
            ? "Pressed \(name)."
            : "Pressed \(name), but the app didn't confirm. Check before you press it again."
    }

    func openItem(_ id: Int) async throws -> String {
        let app = try current()
        guard controls.indices.contains(id - 1) else { throw Problem("That list is out of date.") }
        let control = controls[id - 1], pid = app.processIdentifier
        willAct()
        let done = try await clicking { try Shared.open(control, pid) }
        // A file opens in its own app.
        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != pid,
                front.processIdentifier != getpid(), done.method == "open" || done.method == "double click"
            {
                use(front)
                break
            }
        }
        return "Opened \(done.name)."
    }

    func openPage(_ url: URL) async throws -> String {
        willAct()
        let app = try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
        use(app)
        return "Opened \(url.host ?? "the page")."
    }

    // Browsers are the apps that open both web links and web pages. The usual one first.
    private var foundBrowsers: (apps: [(name: String, url: URL)], at: TimeInterval)?
    private func browserApps() -> [(name: String, url: URL)] {
        if let found = foundBrowsers, MacHands.time - found.at < 300 { return found.apps }
        guard let link = URL(string: "https://example.com") else { return [] }
        let pages = NSWorkspace.shared.urlsForApplications(toOpen: .html)
        var apps: [(name: String, url: URL)] = []
        for url in [NSWorkspace.shared.urlForApplication(toOpen: link)].compactMap({ $0 }) + NSWorkspace.shared.urlsForApplications(toOpen: link) where pages.contains(url) {
            let name = url.deletingPathExtension().lastPathComponent, id = Bundle(url: url)?.bundleIdentifier ?? ""
            if !Policy.blocked.contains(id), !apps.contains(where: { $0.name == name }) { apps.append((name, url)) }
        }
        foundBrowsers = (apps, MacHands.time)
        Known.browsers = apps.map(\.name)
        Known.browserIDs = Set(apps.compactMap { Bundle(url: $0.url)?.bundleIdentifier })
        return apps
    }

    struct Installed { let name: String, id: String, category: String, url: URL, messages: Bool, links: Bool }
    private var foundApps: (apps: [Installed], at: TimeInterval)?
    func installedApps() -> [Installed] {
        if let found = foundApps, MacHands.time - found.at < 300 { return found.apps }
        var apps: [Installed] = []
        for folder in MacHands.folders {
            for file in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() where file.hasSuffix(".app") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(file)
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !Policy.blocked.contains(id) else { continue }
                let info = bundle.infoDictionary ?? [:]
                apps.append(Installed(name: String(file.dropLast(4)), id: id, category: (info["LSApplicationCategoryType"] as? String ?? "").replacingOccurrences(of: "public.app-category.", with: ""), url: url,
                    messages: (info["NSUserActivityTypes"] as? [String] ?? []).contains { $0.contains("Message") }, links: info["CFBundleURLTypes"] != nil))
            }
        }
        foundApps = (apps, MacHands.time)
        // Apps for talking to people. In those, a return can send something.
        Known.chatIDs = Set(apps.filter { $0.messages || $0.category == "social-networking" || $0.category == "business" }.map(\.id))
        Known.messengers = MacHands.chats(apps).map(\.name)
        return apps
    }
    // Calling isn't writing, so an app for calls only counts if it says that it sends messages.
    static func chats(_ apps: [Installed]) -> [Installed] { apps.filter { $0.messages || ($0.category == "social-networking" && !$0.id.hasPrefix("com.apple.")) } }

    func apps() -> [String] { installedApps().map(\.name) }

    // Apps that play, and that take links: an app for making music doesn't.
    func players(_ kind: String) -> [String] {
        let kinds = kind == "music" ? ["music"] : kind == "any" ? ["music", "video"] : ["video"]
        let all = installedApps().filter { kinds.contains($0.category) && $0.links }.map(\.name)
        return all.filter(running) + all.filter { !running($0) }
    }

    // Asks whether there's a website by that name. Only the name itself goes out.
    func website(_ name: String) async -> URL? {
        let key = name.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        guard !key.isEmpty, key.count < 40 else { return nil }
        for end in ["com", "org", "in"] {
            guard let url = URL(string: "https://www.\(key).\(end)") else { continue }
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "HEAD"
            // Some websites answer programs with an error. That's an answer too.
            if let (_, reply) = try? await URLSession.shared.data(for: request), reply is HTTPURLResponse { return url }
        }
        return nil
    }

    // Types into the address bar, so it's the search engine that you picked in the browser.
    func searchWeb(_ query: String, in browser: String?) async throws -> String {
        guard let name = browser ?? browsers().first else { throw Problem("I can't find a browser.") }
        _ = try await open(name)
        _ = try await key("cmd+t")
        try await Task.sleep(nanoseconds: 350_000_000)
        _ = try await key("cmd+l")
        try await Task.sleep(nanoseconds: 150_000_000)
        // The space keeps the browser from completing it to a page that you've visited.
        _ = try await type(query.replacingOccurrences(of: "\n", with: " ") + " ", into: nil)
        _ = try await key("return")
        return "Searched the web for “\(query)”."
    }

    func browsers() -> [String] {
        let all = browserApps().map(\.name)
        return all.filter(running) + all.filter { !running($0) }
    }

    func openPage(_ url: URL, in browser: String) async throws -> String {
        guard let app = browserApps().first(where: { $0.name == browser })?.url else { return try await openPage(url) }
        willAct()
        use(try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()))
        return "Opened \(url.host ?? "the page")."
    }

    func menu(_ path: String, may: () async throws -> Void) async throws -> String {
        let app = try current(), pid = app.processIdentifier
        switch try await background({ Found(find: try findMenu(path, pid)) }).find {
        case .list(let names):
            return "In the menu \(path): " + names.prefix(60).joined(separator: ", ")
        case .item(let element, let title):
            try await may()
            // Many menu items work on the front window only.
            try await bringForward(app)
            let status = AXUIElementPerformAction(element, "AXPress" as CFString)
            guard status == .success || status == .cannotComplete else {
                throw Problem("The app refused the menu item “\(title)”.")
            }
            return "Chose \(title)."
        }
    }

    func bringForward(_ app: NSRunningApplication) async throws {
        willAct()
        let element = AXUIElementCreateApplication(app.processIdentifier)
        for _ in 0..<10 {
            if app.isActive { return }
            AXUIElementSetAttributeValue(element, "AXFrontmost" as CFString, kCFBooleanTrue)
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw Problem("I couldn't bring \(app.localizedName ?? "the app") to the front.")
    }

    private func focused(_ pid: pid_t) -> AXUIElement? {
        asElement(attribute(AXUIElementCreateApplication(pid), "AXFocusedUIElement"))
    }

    func type(_ text: String, into id: Int?) async throws -> String {
        let app = try current()
        let pid = app.processIdentifier
        if let id = id, controls.indices.contains(id - 1), controls[id - 1].role == "AXPopUpButton" {
            return try await choose(text, controls[id - 1], app)
        }
        if let id = id { _ = try await press(id) }
        try await bringForward(app)
        if app.bundleIdentifier == "com.apple.calculator" { return try await calculate(text, pid) }
        guard let field = focused(pid), textKinds.contains(clean(attribute(field, "AXRole")))
        else { throw Problem("No text field has the cursor. Press one first.") }
        guard clean(attribute(field, "AXSubrole")) != "AXSecureTextField" else {
            throw Problem("That's a password field. Please fill it in yourself.")
        }
        // In a field of one line, the new text takes the place of the old.
        if clean(attribute(field, "AXRole")) != "AXTextArea", !((attribute(field, "AXValue") as? String) ?? "").isEmpty {
            _ = try await key("cmd+a")
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        var rest = Array(text)
        while !rest.isEmpty {
            try Task.checkCancellation()
            // If you click somewhere else, the rest must not land there.
            guard app.isActive, let now = focused(pid), CFEqual(now, field) else {
                throw Problem("The cursor moved, so I stopped typing.")
            }
            let part = String(rest.prefix(12))
            rest.removeFirst(min(12, rest.count))
            let units = Array(part.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                else { throw Problem("macOS didn't create the key press.") }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.postToPid(pid)
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        return "Typed the text."
    }

    // Opens a dropdown and picks an option by its name.
    private func choose(_ option: String, _ popup: Control, _ app: NSRunningApplication) async throws -> String {
        let pid = app.processIdentifier
        func shown() -> String { clean(attribute(popup.element, "AXValue")) }
        if shown().lowercased() == option.lowercased() { return "It already shows “\(shown())”." }
        try await bringForward(app)
        // The app may not answer while its menu is open. Don't wait for that.
        Task.detached { _ = AXUIElementPerformAction(popup.element, "AXPress" as CFString) }
        var options: [(name: String, element: AXUIElement)] = []
        for _ in 0..<8 where options.isEmpty {
            try await Task.sleep(nanoseconds: 120_000_000)
            options = Shared.openMenu(popup, pid)
        }
        if let pick = Match.best(option, options.map(\.name)) {
            _ = AXUIElementPerformAction(options[pick].element, "AXPress" as CFString)
            for _ in 0..<8 {
                try await Task.sleep(nanoseconds: 100_000_000)
                if shown() == options[pick].name { break }
            }
            return "Chose “\(options[pick].name)”. It shows “\(shown())”."
        }
        // Never leave a menu open.
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.postToPid(pid)
        }
        throw Problem(options.isEmpty
            ? "The options can't be read."
            : "There's no option “\(option)”. The options are: " + options.prefix(30).map(\.name).joined(separator: "; "))
    }

    // Calculator has no text field. It takes the sum as keys.
    private func calculate(_ sum: String, _ pid: pid_t) async throws -> String {
        let plain = sum.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "x", with: "*")
            .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-").filter { $0 != " " }
        guard plain.allSatisfy({ "0123456789.+-*/=%()".contains($0) }) else {
            throw Problem("Calculator only takes numbers and + - * / =.")
        }
        // Escape first: an old number must not end up in this sum.
        for part in ["\u{1B}", "\u{1B}"] + plain.map(String.init) + (plain.hasSuffix("=") ? [] : ["="]) {
            for down in [true, false] {
                let code: CGKeyCode = part == "\u{1B}" ? 53 : 0
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                else { throw Problem("macOS didn't create the key press.") }
                event.flags = []
                let units = Array(part.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.postToPid(pid)
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        return "Typed the sum."
    }

    private static let codes: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 51, "escape": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121, "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3,
        "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46, "n": 45, "o": 31,
        "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7,
        "y": 16, "z": 6,
    ]

    func key(_ name: String) async throws -> String {
        let app = try current()
        var parts = name.split(separator: "+").map(String.init)
        guard let last = parts.popLast(), let code = MacHands.codes[last] else {
            throw Problem("I don't know the key \(name).")
        }
        var flags: CGEventFlags = []
        for part in parts {
            switch part {
            case "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "option": flags.insert(.maskAlternate)
            case "ctrl": flags.insert(.maskControl)
            default: throw Problem("I don't know the key \(name).")
            }
        }
        try await bringForward(app)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            else { throw Problem("macOS didn't create the key press.") }
            event.flags = flags
            event.postToPid(app.processIdentifier)
        }
        return "Pressed \(name)."
    }

    func open(_ name: String) async throws -> String {
        let wanted = name.lowercased().replacingOccurrences(of: "the ", with: "")
        if let folder = MacHands.folder(wanted) {
            willAct()
            use(try await NSWorkspace.shared.open(folder, configuration: NSWorkspace.OpenConfiguration()))
            return "Opened the folder \(folder.lastPathComponent) in Finder."
        }
        let running = NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.localizedName?.lowercased() == wanted
        }
        guard let url = running?.bundleURL ?? MacHands.installed(wanted) else {
            throw Problem("I can't find an app called \(name).", .noApp)
        }
        if Policy.blocked.contains(Bundle(url: url)?.bundleIdentifier ?? "") {
            throw Problem("I don't control that app, to keep you safe.")
        }
        willAct()
        if let running = running, running.isActive, running == target { return "\(name) is already in front." }
        let app = try await NSWorkspace.shared.openApplication(
            at: url, configuration: NSWorkspace.OpenConfiguration())
        try await ready(app)
        return "Opened \(app.localizedName ?? name)."
    }

    // An app that's just starting isn't a normal app yet, and then its window comes
    // before what's in it. Going on too early would act on the app before it.
    private func ready(_ started: NSRunningApplication) async throws {
        var app = started
        let name = app.localizedName ?? "That app"
        // Some apps update themselves and start again. Then go on with the new one.
        func follow() async throws {
            guard app.isTerminated else { return }
            for _ in 0..<20 {
                if let next = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier ?? "")
                    .first(where: { !$0.isTerminated })
                {
                    app = next
                    return
                }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            throw Problem("\(name) closed again while it was starting.")
        }
        target = nil
        controls = []
        recent = nil
        let end = MacHands.time + 12
        while !app.isFinishedLaunching || app.activationPolicy != .regular, MacHands.time < end {
            try await follow()
            if app.isFinishedLaunching, app.activationPolicy == .accessory, MacHands.time > end - 9 { break }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        guard app.activationPolicy == .regular else {
            throw Problem("\(name) runs in the menu bar and has no window I can use.")
        }
        use(app)
        var pid = app.processIdentifier
        let slow = isChromium(pid) || Shared.isElectron(app)
        var last = -1
        let patience = MacHands.time + (slow ? 10 : 5)
        while MacHands.time < patience {
            try await follow()
            if app.processIdentifier != pid {
                use(app)
                pid = app.processIdentifier
            }
            let now = pid
            if let seen = try? await background({ try scan(now) }) {
                let size = seen.controls.count + seen.text.count
                // Enough to work with, and no longer growing.
                if seen.controls.count > 3, !slow || seen.hasPage, size == last { return }
                last = size
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    // “Downloads”, “my Documents folder”
    private static func folder(_ name: String) -> URL? {
        var words = name.split(separator: " ").map(String.init)
        if words.first == "my" { words.removeFirst() }
        if words.last == "folder" { words.removeLast() }
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard words.count == 1 else { return nil }
        // “Home” alone is Apple's app.
        if words[0] == "home", name.hasSuffix("folder") { return home }
        if words[0] == "applications" { return URL(fileURLWithPath: "/Applications") }
        guard ["downloads", "documents", "desktop", "pictures", "movies"].contains(words[0]) else { return nil }
        return home.appendingPathComponent(words[0].capitalized)
    }

    static var folders: [String] {
        ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications"]
    }

    private static func installed(_ wanted: String) -> URL? {
        var close: [URL] = []
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            for file in names where file.hasSuffix(".app") {
                let title = file.dropLast(4).lowercased()
                let url = URL(fileURLWithPath: folder).appendingPathComponent(file)
                if title == wanted { return url }
                if title.split(separator: " ").contains(Substring(wanted)) { close.append(url) }
            }
        }
        return close.count == 1 ? close[0] : nil
    }

    func read() async throws -> String {
        let pid = try current().processIdentifier
        return try await background { try Shared.visibleText(pid) }
    }

    // Waits until something has changed and two looks in a row are the same. When
    // nothing changes, it waits a little longer, because apps can be slow to react.
    func settle() async {
        let start = MacHands.time
        var last: String?
        while MacHands.time - start < 5 {
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, let app = try? current() else { return }
            let pid = app.processIdentifier
            guard let now = try? await background({ try scan(pid) }) else {
                if MacHands.time - start > 2.5 { return }  // No window. It may still be opening.
                continue
            }
            let print = now.fingerprint
            recent = (now, pid, MacHands.time)
            let changed = print != before || MacHands.time - start > 0.7
            if print == last, changed, !now.loading { return }
            // Something that never stops moving, such as a clock or a video.
            if MacHands.time - start > 1.8, !now.loading { return }
            last = print
        }
    }
}

private struct Found: @unchecked Sendable { let find: MenuFind }

enum Shared {
    static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleURL else { return false }
        return FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }
    // The menu that a dropdown shows. Browsers don't list it anywhere, but it lies
    // over the dropdown, so what's at that place leads to it.
    static func openMenu(_ popup: Control, _ pid: pid_t) -> [(name: String, element: AXUIElement)] {
        var menus = (read(popup.element)?.children ?? []).filter { read($0)?.role == "AXMenu" }
        if menus.isEmpty, let frame = rectangle(
            attribute(popup.element, "AXPosition"), attribute(popup.element, "AXSize"))
        {
            for y in [frame.midY, frame.maxY + 12, frame.minY - 12] {
                var hit: AXUIElement?
                AXUIElementCopyElementAtPosition(
                    AXUIElementCreateSystemWide(), Float(frame.midX), Float(y), &hit)
                var owner: pid_t = 0
                guard let item = hit, read(item)?.role == "AXMenuItem",
                    AXUIElementGetPid(item, &owner) == .success, owner == pid,
                    let menu = asElement(attribute(item, "AXParent"))
                else { continue }
                menus = [menu]
                break
            }
        }
        return (menus.first.flatMap(read)?.children ?? []).compactMap { item in
            guard let node = read(item), !node.name.isEmpty, node.enabled else { return nil }
            return (node.name, item)
        }
    }

    static func pressControl(_ control: Control, _ pid: pid_t) throws -> Pressed {
        try press(control, pid)
    }

    static func open(_ control: Control, _ pid: pid_t) throws -> Pressed {
        try openItem(control, pid)
    }

    // The text in the front window, with what's in text fields but not passwords.
    static func visibleText(_ pid: pid_t) throws -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let window = try frontWindow(app)
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        var lines: [String] = []
        var size = 0
        var visited = 0
        func walk(_ element: AXUIElement, _ depth: Int) {
            visited += 1
            if size > 6000 || visited > maxNodes || depth > maxDepth
                || ProcessInfo.processInfo.systemUptime > deadline
            { return }
            guard let node = read(element), !node.isSecure else { return }
            if node.role == "AXStaticText" || textKinds.contains(node.role) {
                let value = (node.value as? String) ?? ""
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let limit = node.role == "AXTextArea" ? 5000 : 1000
                    lines.append(String(text.prefix(limit)))
                    size += min(limit, text.count)
                }
                return
            }
            for child in node.children {
                walk(child, depth + 1)
            }
        }
        walk(window, 0)
        return lines.isEmpty ? "(No text can be read here. Tell the owner that. Don't guess.)" : lines.joined(separator: "\n")
    }
}
