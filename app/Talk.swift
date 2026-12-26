// Whole jobs that are the same each time, so they need no AI: searching, scrolling,
// and sending a message to somebody.
import Foundation

struct Chat: Equatable, Sendable {
    let who: String
    let app: String
    var seen: [String]
    let until: Date
}

extension Dialog {
    // MARK: What was asked

    static let messengerNames = "whatsapp|messages|imessage|telegram|slack|signal|discord|teams"

    struct Letter: Equatable, Sendable {
        var who: String?
        var app: String?
        var body: String?
    }

    private static func cut(_ text: inout String, _ pattern: String) -> String? {
        let whole = NSRange(text.startIndex..., in: text)
        guard let found = (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]))?.firstMatch(in: text, range: whole),
            let all = Range(found.range, in: text) else { return nil }
        let part = found.numberOfRanges > 1 ? Range(found.range(at: 1), in: text).map { String(text[$0]) } ?? "" : ""
        text.removeSubrange(all)
        text = text.trimmingCharacters(in: .whitespaces)
        return part.trimmingCharacters(in: CharacterSet(charactersIn: " “”\"'"))
    }

    // “Send a message to Asha on WhatsApp saying I'm late”, or any part of it.
    static func letter(_ request: String) -> Letter? {
        var text = request
        var letter = Letter()
        letter.body = cut(&text, #"(?:,? (?:saying|say|that says|telling (?:her|him|them)|with the text)(?: that)?|:) (.+)$"#)
        letter.app = cut(&text, #" (?:on|via|in|using|through|over|from) (?:the |my )?("# + messengerNames + #")\b"#)
        let start = #"^(?:send|write|drop) (?:(?:a|an|the|one) )?(?:new |quick )?(?:(whatsapp|telegram|slack) )?(?:message|msg|text)\b"#
        var rest = text
        if let app = cut(&rest, start) {
            if !app.isEmpty { letter.app = app }
            if letter.body == nil { letter.body = cut(&rest, #" that (.+)$"#) }
            rest = rest.replacingOccurrences(of: #"^(?:to|for) "#, with: "", options: [.regularExpression, .caseInsensitive])
        } else if let app = cut(&rest, #"^(?:(whatsapp)|message|text|ping|msg) "#) {
            if !app.isEmpty { letter.app = app }
            if letter.body == nil { letter.body = cut(&rest, #" that (.+)$"#) }
        } else if ["message", "text", "whatsapp"].contains(text.lowercased()) {
            rest = ""
        } else if letter.app != nil, letter.body == nil, let to = text.range(of: #"^(?:send|tell) .+"#, options: [.regularExpression, .caseInsensitive]) {
            // With the app named: “tell Asha that I'm late”, “send hi to Asha”.
            var part = String(text[to])
            if part.lowercased().hasPrefix("tell ") {
                letter.body = cut(&part, #" that (.+)$"#)
                rest = String(part.dropFirst(5))
            } else {
                guard let who = cut(&part, #" to ([^ ].{0,40})$"#) else { return nil }
                letter.body = String(part.dropFirst(5))
                rest = who
                let things = ["it", "this", "that", "file", "photo", "picture", "screenshot", "link", "pdf", "video", "document", "them"]
                if !Set(Policy.words(letter.body ?? "")).isDisjoint(with: things) { return nil }
            }
        } else { return nil }
        letter.who = person(rest)
        // “Message” can also be a thing on the screen: “text field”, “message list”.
        if let who = letter.who, Policy.words(who).count > 4 { return nil }
        if let app = letter.app { letter.app = app.lowercased() == "imessage" ? "Messages" : app }
        if letter.body?.isEmpty == true { letter.body = nil }
        return letter
    }

    static func person(_ text: String) -> String? {
        let name = text.replacingOccurrences(of: #"^(?:to |for |it's |its |it is |send it to |message |my friend )+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,“”\"'"))
        let nobody = ["", "someone", "somebody", "anyone", "anybody", "a friend", "a person", "a contact", "people", "them", "him", "her"]
        return nobody.contains(name.lowercased()) ? nil : name
    }

    // “Search for the big bang on YouTube”. The place is nil if you didn't say.
    static let internet: Set<String> = ["internet", "web", "online", "google", "browser", "net"]
    static func search(in request: String) -> (query: String, place: String?)? {
        var text = request
        let places = "(?:the |my |a )?((?:internet|web|net|google|(?:web )?browser|safari|brave|chrome|firefox|youtube|wikipedia|amazon|linkedin|github|flipkart|reddit))(?: browser)?"
        if let query = cut(&text, #"^google (?:for )?(.+)$"#) { return (query, "google") }
        if let match = text.range(of: "^search (?:on |in )?" + places + " for .+", options: [.regularExpression, .caseInsensitive]), match.lowerBound == text.startIndex {
            let place = cut(&text, "^search (?:on |in )?" + places + " for ")
            // “Search LinkedIn for … in Brave” names both.
            let browser = cut(&text, " (?:on|in|using|with) (?:the |my )?(safari|brave|chrome|firefox)(?: browser)?$")
            return (text, [place, browser].compactMap { $0?.lowercased() }.joined(separator: " "))
        }
        guard cut(&text, #"^(?:search|look)(?: it)? (?:for|up) "#) != nil else { return nil }
        if cut(&text, #",? online$"#) != nil { return (text, "internet") }
        let last = cut(&text, " (?:on|in|using|with) " + places + "$"), first = last == nil ? nil : cut(&text, " (?:on|in|using|with) " + places + "$")
        let place = [first, last].compactMap { $0?.lowercased() }.joined(separator: " ")
        return text.isEmpty ? nil : (text, place.isEmpty ? nil : place)
    }

    static func searchPage(_ query: String, _ site: String) -> URL? {
        let pages = ["youtube": ("https://www.youtube.com/results", "search_query"), "wikipedia": ("https://en.wikipedia.org/w/index.php", "search"),
            "amazon": ("https://www.amazon.in/s", "k"), "linkedin": ("https://www.linkedin.com/search/results/all/", "keywords"),
            "github": ("https://github.com/search", "q"), "flipkart": ("https://www.flipkart.com/search", "q"), "reddit": ("https://www.reddit.com/search/", "q")]
        guard let (page, field) = pages[site] else { return search(query) }
        var parts = URLComponents(string: page)
        parts?.queryItems = [URLQueryItem(name: field, value: query)]
        return parts?.url
    }

    // Down or up, and whether it goes slowly until you say stop.
    static func scroll(_ request: String) -> (down: Bool, slowly: Bool, place: String?)? {
        var text = request.lowercased(), place: String?
        if let end = text.range(of: #" (?:in|on|through) (?!the (?:page|screen|end|bottom|top)|this|here)(?:the |my )?([\w .]{2,24})$"#, options: .regularExpression) {
            place = String(text[end]).replacingOccurrences(of: #"^ (?:in|on|through) (?:the |my )?"#, with: "", options: .regularExpression)
            text = String(text[..<end.lowerBound])
        }
        func fits(_ pattern: String) -> Bool { text.range(of: "^" + pattern + "$", options: .regularExpression) != nil }
        if fits(#"(?:scroll|go) (?:down |up )?(?:all the way )?(?:to )?(?:the )?(?:very )?(?:end|bottom|top)(?: of (?:the |this )?page)?"#) {
            return (!text.contains("top"), false, place)
        }
        guard fits(#"(?:keep |start |continue )?(?:on )?scroll(?:ing)?(?: down| up)?(?: (?:the|this) page| the screen| here| slowly)?(?: (?:until|till) i (?:say|tell you to) stop)?"#)
        else { return nil }
        return (!text.contains(" up"), true, place)
    }

    static let stopWords: Set<String> = ["stop", "enough", "pause", "wait", "halt", "bas", "ruko", "बस", "रुको", "रुक", "रोको", "स्टॉप"]
    static func saysStop(_ heard: String) -> Bool { !Set(Policy.words(heard)).isDisjoint(with: stopWords) }

    // MARK: Short replies

    static func isHindi(_ text: String) -> Bool { text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } }

    // Did you ask for an answer, or for something to be done?
    static func wantsAnswer(_ said: String) -> Bool {
        let words = Policy.words(plain(said))
        let first: Set<String> = ["what", "whats", "which", "who", "whose", "when", "where", "why", "how", "is", "are", "am", "do", "does", "did", "was", "were",
            "has", "have", "tell", "read", "summarise", "summarize", "summary", "explain", "describe", "list", "find", "check", "count", "any", "make"]
        if let one = words.first, first.contains(one), one != "make" || words.dropFirst().first == "sure" { return true }
        // Also in the middle: “Open Chatter and look when we launch”.
        let anywhere = Set(Policy.words("what whats which who whose when where why how summarise summarize summary क्या किस किसने किसका कब कौन कौनसा कितने कितना कितनी कहाँ कहां कैसे क्यों बताओ बताइए बताना पढ़ो"))
        let text = " " + words.joined(separator: " ") + " "
        return said.contains("?") && !asksPolitely(said) || !anywhere.isDisjoint(with: words)
            || [" tell me ", " read "].contains { text.contains($0) }
    }

    // “Can you open Notes?” is a job, though it's written as a question.
    static func asksPolitely(_ said: String) -> Bool {
        said.range(of: #"^\W*(?:(?:hey|hi|ok|okay|cue|please)\W+)*(?:can|could|would|will) you\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // A question gets its answer. A job gets “Done.”, unless something went wrong.
    static func brief(_ text: String, _ said: String, acted: Bool) -> String {
        let words = Set(Policy.words(text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "n't", with: " not")))
        let bad = !words.isDisjoint(with: ["not", "no", "cannot", "unable", "failed", "but", "left", "couldn", "नहीं", "nothing", "stopped", "end", "top", "sent"])
        if acted, !bad, !wantsAnswer(said) { return isHindi(said) ? "हो गया।" : "Done." }
        if text.count <= 240 || Policy.words(said).contains("read") { return text }
        // Whole sentences only.
        var short = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, _, _, stop in
            if !short.isEmpty, short.count + (part?.count ?? 0) > 240 { stop = true } else { short += part ?? "" }
        }
        return short.trimmingCharacters(in: .whitespaces)
    }

    // “‎Asha Rao, See you, 10:23” is the chat with Asha Rao.
    static func head(_ name: String) -> String {
        let clean = String(name.unicodeScalars.filter { $0.properties.generalCategory != .format })
        return (clean.split(whereSeparator: { ",\n·".contains($0) }).first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }

    // What came in since: not the time, not “typing…”, and not what you wrote.
    static func fresh(_ lines: [String], _ chat: Chat) -> [String] {
        var known: [String: Int] = [:]
        for line in chat.seen { known[line, default: 0] += 1 }
        let clean = { (text: String) in String(text.unicodeScalars.filter { $0.properties.generalCategory != .format }).trimmingCharacters(in: .whitespacesAndNewlines) }
        var new: [String] = []
        for line in lines {
            if known[line, default: 0] > 0 { known[line]! -= 1; continue }
            var text = clean(line)
            let lower = text.lowercased()
            // WhatsApp describes each message: “message, Hello, 10:23 AM, Received from Asha”.
            if lower.hasPrefix("your message") || lower.contains(", sent to ") { continue }
            if let from = text.range(of: #",? *(?:\d{1,2}:\d{2}(?: ?[ap]m)?,? *)?received (?:from|in) .*$"#, options: [.regularExpression, .caseInsensitive]) {
                text = String(text[..<from.lowerBound])
                if text.lowercased().hasPrefix("message, ") { text = String(text.dropFirst(9)) }
            }
            let small = text.lowercased()
            if small.isEmpty || small == chat.who.lowercased() || new.contains(text) { continue }
            if small.range(of: #"^(?:(?:today|yesterday),? *(?:at )?)?(?:\d{1,2}[:.]\d{2}(?: ?[ap]m)?)?$|^(?:online|typing.*|.* is typing.*|recording.*|last seen.*|delivered.*|read.*\d.*|read|sent|seen|today|yesterday|\d+ unread.*|click here.*|select for.*)$"#,
                options: .regularExpression) != nil { continue }
            new.append(text)
        }
        return new
    }
}

@MainActor extension Agent {
    // MARK: Searching

    func search(_ query: String, _ place: String, rest: String?) async throws -> Ending {
        let browsers = hands.browsers()
        let words = place.lowercased().split(separator: " ").map(String.init).filter { $0 != "browser" }
        let named = browsers.first { name in words.contains { name.lowercased().contains($0) } }
        let site = words.first { word in !browsers.contains { $0.lowercased().contains(word) } } ?? place
        guard let url = Dialog.searchPage(query, site) else { throw Problem("I can't search for that.") }
        progress("Searching…")
        _ = try await go(url, in: named ?? browser ?? browsers.first)
        acted += 1
        guard let rest = rest else { return .finished("Done.") }
        await hands.settle()
        return try await work(rest, opened: true)
    }

    // MARK: Scrolling

    // On and on until you say stop, or until the page ends.
    func scroll(down: Bool, slowly: Bool) async throws -> Ending {
        halted = false
        if slowly {
            progress("Scrolling. Tell me when to stop.")
            scrolling(true)
        }
        defer { if slowly { scrolling(false) } }
        // Chromium only tells about its page after it was asked for the first time.
        for _ in 0..<4 {
            guard let now = try? await look(), Hints.browsers.contains(now.bundle), now.pageMissing || now.items.count < 3 else { break }
            try await Task.sleep(nanoseconds: scrollPause / 3)
        }
        var still = 0
        for step in 0..<400 {
            try Task.checkCancellation()
            if halted { return .finished("Stopped.") }
            still = try await hands.scroll(down: down) ? 0 : still + 1
            // A page can load more when you reach its end. So it looks twice.
            if still >= 2 { return .finished(step < 2 ? "This doesn't scroll any further." : down ? "That's the end." : "That's the top.") }
            for _ in 0..<(slowly || still > 0 ? 10 : 1) where !halted { try await Task.sleep(nanoseconds: scrollPause / 10) }
        }
        return .finished("Stopped.")
    }

    // MARK: Messages

    func write(_ letter: Dialog.Letter) async throws -> Ending {
        var letter = letter
        let apps = hands.messengers()
        if let app = letter.app {
            guard let real = Dialog.choice(app, apps) else {
                letter.app = nil
                pending = .message(letter, options: [])
                return .question("I can't find \(app). " + Agent.whereTo(apps))
            }
            letter.app = real
        }
        // Where you wrote to them before.
        if letter.app == nil, let who = letter.who, let before = memory["app:" + who.lowercased()], apps.contains(before) { letter.app = before }
        func ask(_ text: String) -> Ending { pending = .message(letter, options: []); return .question(text) }
        guard let who = letter.who else { return ask("Who should I message?") }
        guard let app = letter.app else {
            return apps.isEmpty ? .finished("I can't find an app for messages.") : ask(Agent.whereTo(apps))
        }
        guard let body = letter.body?.replacingOccurrences(of: "\n", with: " "), !body.isEmpty else { return ask("What should I say?") }

        progress("Looking for \(who)…")
        var (names, screen) = try await findChat(who, app)
        memory.learn("app:" + who.lowercased(), app)
        let key = "name:" + who.lowercased() + "|" + app
        if names.count > 1, let before = memory[key], names.contains(before) { names = [before] }
        guard names.count == 1, let name = names.first else {
            if names.isEmpty {
                letter.who = nil
                return ask("I can't find \(who) in \(app). What's the name there?")
            }
            pending = .message(letter, options: Array(names.prefix(4)))
            return .question("Which one: \(Dialog.either(Array(names.prefix(4))))?")
        }
        // The question names the chat as it's saved, so a wrong one shows.
        guard let row = screen.items.first(where: { Agent.isChat($0) && Dialog.head($0.name) == name }) else { throw Problem("The chat with \(name) is gone.") }
        guard await approve(Policy.Question(text: "Send “\(body)” to \(name) on \(app)?", always: true)) != .no else {
            return .finished("OK, I didn't send it.")
        }
        try Task.checkCancellation()
        progress("Sending…")
        _ = try await hands.press(row.id)
        await hands.settle()
        var now = try await look()
        guard now.app == screen.app, let field = Agent.messageField(now) else { throw Problem("I opened the chat, but I can't find where to type. Nothing was sent.") }
        guard field.value.isEmpty || Policy.words(field.value).joined() == Policy.words(field.name).joined() else {
            throw Problem("There's a draft in that chat already, so I sent nothing.")
        }
        // Nothing is typed unless this really is the chat with that person.
        guard await hands.lines(in: app).contains(where: { Dialog.head($0) == name }) || Dialog.head(now.window) == name else {
            throw Problem("I'm not sure that this is the chat with \(name), so I sent nothing.")
        }
        _ = try await hands.type(body, into: field.id)
        await hands.settle()
        now = try await look()
        guard now.app == screen.app, let typed = Agent.messageField(now), typed.value.contains(body) else {
            throw Problem("I couldn't type it properly, so I sent nothing.")
        }
        _ = try await hands.key("return")
        await hands.settle()
        now = try await look()
        acted += 1
        if let left = Agent.messageField(now), left.value.contains(body) { return .finished("It's typed, but not sent. Please press send.") }
        chat = Chat(who: name, app: app, seen: await hands.lines(in: app), until: self.now().addingTimeInterval(15 * 60))
        return .finished("Sent.")
    }

    static func whereTo(_ apps: [String]) -> String { "Where should I send it: \(Dialog.either(apps))?" }
    static func isChat(_ item: Item) -> Bool { !Policy.isText(item) && ["row", "button", "link", "cell"].contains(item.kind) }
    static func messageField(_ screen: Screen) -> Item? {
        let fields = screen.items.filter { Policy.isText($0) && !Policy.isSearch($0) }
        return fields.first { !Set(Policy.words($0.name)).isDisjoint(with: ["message", "compose", "imessage"]) } ?? (fields.count == 1 ? fields[0] : nil)
    }

    // Uses the app's own search. Says which chats fit: one, none or several.
    private func findChat(_ who: String, _ app: String) async throws -> ([String], Screen) {
        _ = try await hands.open(app)
        await hands.settle()
        _ = try await hands.key("cmd+f")
        await hands.settle()
        var screen = try await look()
        func box(_ screen: Screen) -> Item? {
            screen.items.first { Policy.isText($0) && Policy.isSearch($0) && $0.states.contains("cursor here") }
                ?? screen.items.first { Policy.isText($0) && Policy.isSearch($0) }
        }
        guard let field = box(screen) else { throw Problem("I can't find the search in \(app).") }
        _ = try await hands.type(who, into: field.id)
        let wanted = Set(Policy.words(who))
        var names: [String] = []
        for _ in 0..<8 {
            await hands.settle()
            screen = try await look()
            var now: [String] = []
            for item in screen.items where Agent.isChat(item) {
                let name = Dialog.head(item.name)
                if wanted.isSubset(of: Policy.words(name)), !now.contains(name) { now.append(name) }
            }
            if !now.isEmpty, now == names { break }
            names = now
            try await Task.sleep(nanoseconds: scrollPause / 5)
        }
        let exact = names.filter { $0.lowercased() == who.lowercased() }
        return (exact.count == 1 ? exact : names, screen)
    }

    // Called now and then. What the other person wrote is only read out. It never
    // goes to the AI, so nobody can give orders through a message.
    func news() async -> String? {
        guard var open = chat else { return nil }
        guard now() < open.until else { chat = nil; return nil }
        let lines = await hands.lines(in: open.app)
        // Another chat is open there now, or the window is away.
        guard lines.contains(where: { Dialog.head($0) == open.who }) else { return nil }
        let new = Dialog.fresh(lines, open)
        open.seen = lines
        chat = open
        guard !new.isEmpty, chat == open else { return nil }
        pending = .message(Dialog.Letter(who: open.who, app: open.app, body: nil), options: [])
        return "\(open.who) says: \(new.joined(separator: ". ").prefix(600))\nWhat should I reply?"
    }

    func answer(_ letter: Dialog.Letter, _ options: [String], _ said: String) async throws -> Reply {
        var letter = letter
        let words = Policy.words(said), plain = words.joined(separator: " ")
        if ["cancel", "stop", "nothing", "never mind", "nevermind", "forget it", "leave it", "don t send", "don t send it", "don t reply", "no reply", "कुछ नहीं"].contains(plain) {
            return .done(.finished("OK."))
        }
        // A whole new request, not an answer.
        if letter.who == nil || letter.app == nil || !options.isEmpty {
            if ["open", "launch", "scroll", "search", "move", "close", "play"].contains(words.first ?? "") || words.count > 8 { return .somethingElse }
        }
        if !options.isEmpty {
            guard let one = Dialog.choice(said, options) else { return .somethingElse }
            if let who = letter.who, let app = letter.app { memory.learn("name:" + who.lowercased() + "|" + app, one) }
            letter.who = one
        } else if letter.who == nil {
            // “Asha, on WhatsApp”
            let part = Dialog.letter("message " + said)
            letter.who = part?.who ?? Dialog.person(said)
            letter.app = letter.app ?? part?.app
        } else if letter.app == nil {
            guard let app = Dialog.choice(said, hands.messengers()) else {
                if Consent.answer(said) == false { return .done(.finished("OK.")) }
                pending = .message(letter, options: [])
                return .done(.question(Agent.whereTo(hands.messengers())))
            }
            letter.app = app
        } else {
            letter.body = said.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^(?:say|tell (?:her|him|them)(?: that)?|reply(?: with| that)?|write) "#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return .done(try await write(letter))
    }
}
