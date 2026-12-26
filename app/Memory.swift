// What Cue remembers. Session: until you reset it or quit Cue. Forever: in one
// small file on this Mac. A remembered answer never replaces a yes.
import Foundation

final class Memory {
    struct Kept: Codable, Equatable {
        var choices: [String: String] = [:]
        var facts: [String] = []
    }
    let file: URL?
    private(set) var session = Kept()
    private(set) var forever = Kept()
    var recent: [String] = []  // The answers in the current talk, for “remember it forever”.

    init(_ file: URL? = nil) {
        self.file = file
        if let file = file, let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(Kept.self, from: data) { forever = kept }
    }

    static var standard: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Cue/memory.json")
    }

    subscript(key: String) -> String? { session.choices[key] ?? forever.choices[key] }
    var facts: [String] { forever.facts + session.facts.filter { !forever.facts.contains($0) } }

    func learn(_ key: String, _ value: String) {
        session.choices[key] = value
        used(key)
    }
    func used(_ key: String) { recent = recent.filter { $0 != key } + [key] }

    func add(_ fact: String) { if !facts.contains(fact) { session.facts = (session.facts + [fact]).suffix(20) } }

    func keep(_ keys: [String], _ facts: [String]) throws {
        var new = forever
        for key in keys { if let value = self[key] { new.choices[key] = value } }
        for fact in facts where !new.facts.contains(fact) { new.facts.append(fact) }
        if let file = file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let coder = JSONEncoder()
                coder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try coder.encode(new).write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch { throw Problem("I couldn't save that.") }
        }
        forever = new
    }

    func reset() { session = Kept(); recent = [] }

    // For the AI: only what you told it, the fitting things first, and never much.
    func text(for request: String) -> String {
        let words = Set(Policy.words(request).filter { $0.count > 2 })
        let sorted = facts.enumerated().sorted {
            let a = words.intersection(Policy.words($0.element)).count, b = words.intersection(Policy.words($1.element)).count
            return (a, $0.offset) > (b, $1.offset)
        }
        var text = ""
        for fact in sorted.map(\.element).prefix(6) where text.count + fact.count < 400 { text += "\n- " + fact }
        return text.isEmpty ? "" : "\nThe owner told you earlier:" + text
    }

    // MARK: In words

    static func say(_ key: String, _ value: String) -> String {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "browser": return "\(Dialog.short(value)) for websites"
        case "app": return "\(value) for \(parts.last!.capitalized)"
        case "name": return "\(value) when you say \(parts.last!.split(separator: "|")[0].capitalized)"
        case "play": return "\(value) for \(parts.last! == "any" ? "playing things" : parts.last!)"
        case "room": return "\(value) for your sessions"
        case "search": return value == "here" ? "searching in \(parts.last!) itself" : "searching on the \(value == "internet" ? value : value.capitalized) from \(parts.last!)"
        default: return value
        }
    }
    var summary: String {
        let choices = forever.choices.merging(session.choices) { $1 }.sorted { $0.key < $1.key }.map { Memory.say($0.key, $0.value) }
        let all = choices + facts
        return all.isEmpty ? "Nothing yet." : all.joined(separator: ". ") + "."
    }

    static func isSecret(_ text: String) -> Bool {
        !Set(Policy.words(text)).isDisjoint(with: ["password", "passwords", "passcode", "pin", "otp", "cvv", "पासवर्ड", "पिन"])
            || text.range(of: #"(?:\d[ \-]?){12,}"#, options: .regularExpression) != nil
    }

    enum Command: Equatable { case reset, recall, keepLast, keep(String), fact(String) }

    static func command(_ said: String) -> Command? {
        let text = Dialog.plain(said)
        func fits(_ pattern: String) -> Bool { text.range(of: "^(?:" + pattern + ")$", options: [.regularExpression, .caseInsensitive]) != nil }
        if fits(#"reset(?: (?:the|your|this|my))?(?: (?:session|memory|yourself|everything))?|start (?:over|fresh|again)|(?:start )?(?:a )?new session|(?:clear|forget) (?:the|this|your|our) (?:session|conversation|memory)|रीसेट(?: करो)?"#) { return .reset }
        if fits(#"what (?:do|did|have) you (?:remember|remembered)(?: about me| forever)?"#) { return .recall }
        guard fits(#"(?:and |always |yes,? |also,? |great,? |good,? )*remember\b.*"#) || (text.contains("याद ") && Policy.words(text).contains { $0.unicodeScalars.starts(with: "रख".unicodeScalars) }) else { return nil }
        let long = #"\b(?:forever|permanently|for good|always|for ever)\b|हमेशा(?: के लिए)?"#
        let isLong = text.range(of: long, options: [.regularExpression, .caseInsensitive]) != nil
        var rest = text.replacingOccurrences(of: long, with: "", options: [.regularExpression, .caseInsensitive])
        rest = rest.replacingOccurrences(of: #"^.*?\bremember\b[ ,:]*(?:that\b)?|याद \S+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.:!"))
        let empty = Set(Policy.words(rest)).isSubset(of: Policy.words("it this that them these my answer choice in your memory permanent the इसे यह ये को"))
        if empty { return isLong ? .keepLast : nil }
        // “Remember to call Mum” is a reminder, not a fact.
        if rest.lowercased().hasPrefix("to ") { return nil }
        return isLong ? .keep(rest) : .fact(rest)
    }
}

@MainActor extension Agent {
    func remember(_ command: Memory.Command) -> Ending {
        switch command {
        case .reset:
            memory.reset()
            topic = nil
            lastDone = .nothing
            history = []
            pending = nil
            chat = nil
            return .finished("Done.")
        case .recall: return .finished(memory.summary)
        case .keepLast:
            guard !memory.recent.isEmpty else {
                pending = .remember
                return .question("What should I remember?")
            }
            return store(memory.recent, [])
        case .keep(let fact), .fact(let fact):
            guard !Memory.isSecret(fact) else { return .finished("I don't keep passwords, codes or card numbers.") }
            let choice = self.choice(in: fact)
            if let (key, value) = choice { memory.learn(key, value) }
            if case .fact = command {
                if choice == nil { memory.add(fact) }
                return .finished("OK, until you reset me or quit.")
            }
            return store(choice.map { [$0.0] } ?? [], choice == nil ? [fact] : [])
        }
    }

    private func store(_ keys: [String], _ facts: [String]) -> Ending {
        do { try memory.keep(keys, facts) } catch { return .finished(error.localizedDescription) }
        let what = keys.compactMap { key in memory[key].map { Memory.say(key, $0) } } + facts
        return .finished("OK, I'll remember: \(what.joined(separator: ", ")).")
    }

    // “My browser is Kestrel” and “I message Asha on Pingo” answer Cue's own questions.
    private func choice(in fact: String) -> (String, String)? {
        let words = Set(Policy.words(fact))
        if let browser = Dialog.choice(fact, hands.browsers()), !words.isDisjoint(with: ["browser", "websites", "website", "sites", "web", "internet"]) {
            return ("browser", browser)
        }
        let ask = fact.replacingOccurrences(of: #"^i (?:always )?"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let letter = Dialog.letter(ask), let who = letter.who, let named = letter.app, letter.body == nil, let app = Dialog.choice(named, hands.messengers()) {
            return ("app:" + who.lowercased(), app)
        }
        return nil
    }

    // Websites open in the browser you chose before.
    var browser: String? { memory["browser"].flatMap { hands.browsers().contains($0) ? $0 : nil } }
    func go(_ url: URL, in named: String? = nil, as name: String? = nil) async throws -> String {
        let used = named ?? browser, result: String
        if let browser = used { result = try await hands.openPage(url, in: browser) } else { result = try await hands.openPage(url) }
        let host = (url.host ?? "").split(separator: ".").filter { !["www", "com", "in", "org", "net", "co", "so", "example"].contains($0) }.last.map(String.init) ?? ""
        // Without a named browser, the one that opened it is in front now.
        let app = await used == nil ? ((try? look())?.app ?? "") : used!
        topic = Topic(name: name ?? host, app: app, at: now())
        return result
    }

    // “Open Worklane”, and then only “scroll”: that's about Worklane, also if another
    // app is in front by now. After ten minutes, it's about what's in front.
    struct Topic: Equatable { var name: String, app: String, at: Date }

    private func isShown(_ topic: Topic, _ screen: Screen) -> Bool {
        screen.app == topic.app && (topic.name == topic.app || !Recipes.isBrowser(screen) || screen.window.lowercased().contains(topic.name.lowercased()))
    }
    func backToTopic() async {
        guard let topic = topic, now().timeIntervalSince(topic.at) < 600, let screen = try? await look(), !isShown(topic, screen) else { return }
        if await hands.bring(topic.name, in: topic.app) {
            self.topic?.at = now()
            await hands.settle()
        }
    }
    func talkingAbout(_ screen: Screen) -> String {
        guard let topic = topic, now().timeIntervalSince(topic.at) < 600, !isShown(topic, screen) else { return "" }
        return "\nThe owner last opened \(topic.name)" + (topic.name == topic.app ? "." : " in \(topic.app).")
    }
}
