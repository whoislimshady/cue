// Working in a chat app with an AI in it: “go to the launch chat and ask …”, “build this
// in the website session”. It finds the chat in the app's own list, asks if you didn't say
// which one, and asks before it sends. All names are read from the screen.
import Foundation

extension Dialog {
    struct Room: Equatable, Sendable {
        var app: String?
        var name: String?
        var body: String?
        var kind = "session"  // What you called it: chat, session or project.
        var send = true
    }
    private static let kinds = "chat|session|project|conversation"

    static func room(_ request: String) -> Room? {
        var room = Room(), text = request.trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        func parts(_ pattern: String) -> [String]? {
            let whole = NSRange(text.startIndex..., in: text)
            guard let found = (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]))?.firstMatch(in: text, range: whole) else { return nil }
            return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: " ,“”\"'")) } ?? "" }
        }
        func filled(_ text: String) -> String? {
            let gone = ["", "a", "the", "my", "this", "that", "some", "which", "another", "one of my", "one"]
            return gone.contains(text.lowercased()) ? nil : text
        }
        if let end = text.range(of: #"[,.]? (?:but |and )?(?:don'?t|do not|without) send(?:ing)?(?: it)?(?: yet)?$"#, options: [.regularExpression, .caseInsensitive]) {
            room.send = false
            text = String(text[..<end.lowerBound])
        }
        let job = "ask|tell(?: it)?(?: to)?|say|type|write|build|make|fix|add|create|continue|run|change|test|explain|update|check"
        // “Go to the launch chat in Chatter and ask when we launch”
        if let found = parts(#"^(?:in|go to|open|switch to|use) (?:the |my )?(?:("# + kinds + #") (?:called |named )?(.{1,50}?)|(.{1,50}?) ("# + kinds + #"))(?: (?:in|on|of) (?:the )?([\w .]{2,30}?))?(?:,? and then|,? then|,? and|,) ("# + job + #")\b[ :]*(.+)$"#) {
            room.kind = (found[0] + found[3]).lowercased()
            room.name = filled(found[1] + found[2])
            room.app = filled(found[4])
            let verb = found[5].lowercased()
            room.body = ["ask", "say", "type", "write", "tell"].contains(verb) || verb.hasPrefix("tell") ? found[6] : found[5] + " " + found[6]
            return room
        }
        // “Build a login page in the website session”
        if let found = parts(#"^((?:"# + job + #")\b.+?) in (?:(?:the |my |a )?(?:("# + kinds + #") (?:called |named )(.{1,50}?)|(.{0,50}?) ?("# + kinds + #")))(?: (?:in|on|of) (?:the )?([\w .]{2,30}))?$"#) {
            room.kind = (found[1] + found[4]).lowercased()
            room.name = filled(found[2] + found[3])
            room.app = filled(found[5])
            room.body = found[0].replacingOccurrences(of: #"^(?:ask|say|type|write|tell it to|tell it)[ :]+"#, with: "", options: [.regularExpression, .caseInsensitive])
            return room
        }
        // “List my sessions”, “which projects do I have in Chatter”
        if let found = parts(#"^(?:list|show|read|tell me|what are|which|what)(?: me)?(?: all)?(?: of)?(?: the| my)? ("# + kinds + #")s?(?: names?)?(?: (?:do i have|are there))?(?: (?:in|on|of) (?:the )?([\w .]{2,30}))?$"#) {
            room.kind = found[0].lowercased()
            room.app = filled(found[1])
            return room
        }
        if let found = parts(#"^((?:build|implement) .+)$"#) { room.body = found[0]; return room }
        // “Ask Chatter to build a login page”. Only if that's an app.
        if let found = parts(#"^(?:ask|tell) ([\w .]{2,30}?) (?:to )?((?:"# + job + #")\b.+)$"#) {
            room.app = found[0]
            room.body = found[1]
            return room
        }
        return nil
    }

    // The chats in the list at the side, newest first as the app shows them.
    static func rooms(_ screen: Screen, _ kind: String) -> [Item] {
        let places: Set<String> = ["sidebar", "recents", "recent", "chats", "sessions", "projects", "conversations", "pinned", "starred", "history", "today", "yesterday", "previous", "older"]
        let tools: Set<String> = ["new", "search", "back", "forward", "settings", "sidebar", "more", "options", "rename", "filter", "collapse", "expand", "home", "profile", "account", "download", "customize", "close", "minimize", "zoom"]
        var seen: Set<String> = []
        let all = screen.items.filter { item in
            guard ["row", "link", "button", "cell", "radio", "tab"].contains(item.kind), !item.name.isEmpty, item.name.count < 120,
                !Set(Policy.words(item.section)).isDisjoint(with: places) else { return false }
            let words = Policy.words(item.name)
            if words.count <= 4, !Set(words).isDisjoint(with: tools) { return false }
            if words.count == 1, places.contains(words[0]) || ["code", "chat", "artifacts"].contains(words[0]) { return false }
            return seen.insert(roomName(item.name).lowercased()).inserted
        }
        // Some apps list projects apart.
        let own = all.filter { Policy.words($0.section).contains { $0.hasPrefix(kind) } }
        return own.isEmpty ? all : own
    }
    static func roomName(_ name: String) -> String {
        name.replacingOccurrences(of: #",? (?:awaiting your input|running|unread|idle|working|done|completed|needs input)$"#, with: "", options: [.regularExpression, .caseInsensitive])
    }
}

@MainActor extension Agent {
    nonisolated static func promptField(_ screen: Screen) -> Item? {
        screen.items.last { Policy.isText($0) && !Policy.isSearch($0) && !Set(Policy.words($0.name)).isDisjoint(with: ["prompt", "message", "ask", "reply", "chat"]) }
    }

    func room(_ wanted: Dialog.Room, from start: Int = 0, list: Bool = false) async throws -> Ending? {
        var room = wanted
        func ask(_ text: String) -> Ending { pending = .room(room, from: start); return .question(text) }
        var screen = try await look()
        if let name = room.app {
            guard let app = app(name) ?? Dialog.choice(name, screen.openApps) else { return nil }
            // A chat with a person is a message, and has its own way.
            if hands.messengers().contains(app) { return nil }
            room.app = app
            if screen.app != app { _ = try await hands.open(app); await hands.settle(); screen = try await look() }
            topic = Topic(name: app, app: app, at: now())
        } else if Agent.promptField(screen) != nil, !Known.chatIDs.contains(screen.bundle), !Recipes.isBrowser(screen) {
            room.app = screen.app
        } else if let before = memory["room"], app(before) != nil {
            room.app = before
            return try await self.room(room, from: start, list: list)
        } else {
            // “Fix the bug in this project” can be about what's open here.
            guard room.name != nil && room.kind != "chat" || room.body?.lowercased().hasPrefix("build") == true || room.body == nil else { return nil }
            return ask("In which app?")
        }
        memory.learn("room", room.app!)
        // The list may be folded away.
        if Dialog.rooms(screen, room.kind).isEmpty, let open = screen.items.first(where: { $0.kind == "button" && $0.name.range(of: #"^(?:show|open|expand) (?:the )?(?:sidebar|side bar|history|chats)"#, options: [.regularExpression, .caseInsensitive]) != nil }) {
            _ = try await perform(Step("press", id: open.id, effect: "none"), screen)
            await hands.settle()
            screen = try await look()
        }
        let rooms = Dialog.rooms(screen, room.kind), names = rooms.map { Dialog.roomName($0.name) }
        if list || room.name == nil && room.body == nil {
            let part = Array(names.dropFirst(start).prefix(5))
            guard !part.isEmpty else { return .finished(start > 0 ? "That's all." : "I can't see any \(room.kind)s in \(room.app!).") }
            let more = names.count > start + 5
            pending = .room(room, from: start + 5)
            return .question("\(part.joined(separator: ". ")). " + (more ? "Which one? Or say more." : "Which one?"))
        }
        guard let name = room.name else { return ask("In which \(room.kind)? If you don't know, I can list them.") }
        let fits = Agent.fitting(name, names)
        guard fits.count == 1 else {
            room.name = nil
            pending = .room(room, from: 0)
            return .question(fits.isEmpty ? "I can't see a \(room.kind) called \(name). Should I list them?" : "Which one: \(Dialog.either(Array(fits.prefix(4)).map { names[$0] }))?")
        }
        let chosen = names[fits[0]]
        progress("Opening \(chosen)…")
        _ = try await perform(Step("press", id: rooms[fits[0]].id, effect: "none"), screen)
        acted += 1
        await hands.settle()
        guard let body = room.body?.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression), !body.isEmpty else { return .finished("Opened \(chosen).") }
        for _ in 0..<8 {
            screen = try await look()
            if Agent.promptField(screen) != nil, isOpen(chosen, screen) { break }
            try await Task.sleep(nanoseconds: scrollPause / 4)
            await hands.settle()
        }
        guard isOpen(chosen, screen) else { throw Problem("I'm not sure that \(chosen) is open, so I wrote nothing.") }
        guard let box = Agent.promptField(screen) else { throw Problem("I opened \(chosen), but I can't find where to write.") }
        guard box.value.isEmpty || Policy.words(box.value) == Policy.words(box.name) else { throw Problem("There's a draft in \(chosen) already, so I wrote nothing.") }
        if room.send {
            guard await approve(Policy.Question(text: "Send “\(body)” to \(chosen) in \(room.app!)?", always: true)) != .no else { return .finished("OK, I didn't send it.") }
            try Task.checkCancellation()
        }
        _ = try await hands.type(body, into: box.id)
        await hands.settle()
        screen = try await look()
        guard screen.app == room.app, isOpen(chosen, screen), let typed = Agent.promptField(screen), typed.value.contains(body) else { throw Problem("I couldn't type it properly, so I sent nothing.") }
        guard room.send else { return .finished("It's written in \(chosen), but not sent.") }
        if let send = screen.items.first(where: { $0.kind == "button" && $0.enabled && ["send", "send message", "send prompt", "submit"].contains($0.name.lowercased()) }) { _ = try await hands.press(send.id) } else { _ = try await hands.key("return") }
        await hands.settle()
        lastDone = .sent
        if let left = Agent.promptField(try await look()), left.value.contains(body) { return .finished("It's typed, but not sent. Please press send.") }
        return .finished("Sent.")
    }

    private func isOpen(_ name: String, _ screen: Screen) -> Bool {
        let words = Set(Policy.words(name))
        return words.isSubset(of: Policy.words(screen.window)) || screen.items.contains { $0.states.contains("selected") && words.isSubset(of: Policy.words($0.name)) }
            || screen.items.contains { !Set(Policy.words($0.section)).contains("sidebar") && Policy.words($0.name).contains("rename") && words.isSubset(of: Policy.words($0.name)) }
    }

    static func fitting(_ name: String, _ names: [String]) -> [Int] {
        let wanted = Policy.words(name).filter { !["the", "my", "one", "called"].contains($0) }
        guard !wanted.isEmpty else { return [] }
        let same = names.indices.filter { Policy.words(names[$0]) == wanted }
        if same.count == 1 { return same }
        let joined = wanted.joined()
        return names.indices.filter { Set(wanted).isSubset(of: Policy.words(names[$0])) || joined.count > 4 && Policy.words(names[$0]).joined().contains(joined) }
    }

    func answer(_ waiting: Dialog.Room, _ from: Int, _ said: String) async throws -> Reply {
        var room = waiting
        let text = Dialog.plain(said), words = Policy.words(text), all = Set(words), line = words.joined(separator: " ")
        if ["never mind", "nevermind", "forget it", "leave it", "cancel", "no", "stop", "none"].contains(line) { return .done(.finished("OK.")) }
        let unsure = line.range(of: #"don t (?:know|remember)|not sure|no idea|^(?:list|show|tell|read|which|what)\b|पता नहीं|नहीं पता"#, options: .regularExpression) != nil
        if let kind = ["project", "session", "chat"].first(where: { kind in words.contains(kind) || words.contains(kind + "s") }) { room.kind = kind }
        if room.app == nil {
            guard let app = app(text) ?? Dialog.choice(said, hands.apps()) else { return .somethingElse }
            room.app = app
            return try await self.room(room).map { .done($0) } ?? .somethingElse
        }
        if unsure || line == "yes" || line == "yeah" { return try await self.room(room, list: true).map { .done($0) } ?? .somethingElse }
        if all.contains("more") || ["next", "go on"].contains(line) { return try await self.room(room, from: from, list: true).map { .done($0) } ?? .somethingElse }
        if ["open", "launch", "scroll", "search", "move", "play", "send"].contains(words.first ?? "") || words.count > 9 { return .somethingElse }
        room.name = text.replacingOccurrences(of: #"^(?:in |the |my |use )+|(?: one| session| chat| project)+$"#, with: "", options: [.regularExpression, .caseInsensitive])
        // “The second one” of those it has just read out.
        let order = ["first": 0, "second": 1, "third": 2, "fourth": 3, "fifth": 4]
        if let n = words.compactMap({ order[$0] }).first, words.count <= 4 {
            let names = Dialog.rooms(try await look(), room.kind).map { Dialog.roomName($0.name) }, at = max(0, from - 5) + n
            if names.indices.contains(at) { room.name = names[at] }
        }
        return try await self.room(room).map { .done($0) } ?? .somethingElse
    }
}
