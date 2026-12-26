// Talking like a helpful person: it asks for what's missing, one thing at a time,
// and otherwise says little. None of this needs the AI.
import Foundation

// A question from Cue that waits for your answer.
indirect enum Pending: Equatable, Sendable {
    case site(name: String, url: URL?, browsers: [String], rest: String?)
    case window(app: String?, place: String?, apps: [String])
    case search(query: String, app: String, rest: String?)
    case message(Dialog.Letter, options: [String])
    case post(Dialog.Post)
    case play(Dialog.Play, options: [String])
    case room(Dialog.Room, from: Int)  // Which chat or project.
    case remember  // What should I remember?
    case fix(Pending)  // It used a remembered answer. “No, in Kestrel” changes it.
}

enum Dialog {
    static func asksWhatsOpen(_ text: String) -> Bool {
        text.range(of: #"^(?:tell me )?(?:what|which)(?: all)?(?: are)?(?: the)? ?(?:apps?|applications?|programs?)?(?: all)? ?(?:are|is|do i have)? ?(?:the apps? )?(?:open|opened|running)(?: right now| now| currently| on my mac)?\W*$"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    // “Search for X and open the first one”: the first job, and the whole request if
    // there's more. “Salt and pepper” is one thing.
    static func firstJob(_ text: String) -> (String, String?) {
        let next = #"(?:,? and then|,? then|,? and|,) (?=(?:open|click|press|tell|read|play|show|give|find|summari[sz]e|scroll|save|copy|write|buy|check|go) )"#
        guard let end = text.range(of: next, options: [.regularExpression, .caseInsensitive]) else { return (text, nil) }
        return (String(text[..<end.lowerBound]), text)
    }

    // “can you please open X for me?” is “open X”.
    static func plain(_ request: String) -> String {
        var text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        func cut(_ pattern: String) {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        cut(#"^(?:(?:hey|hi|ok|okay|so|cue|please|just|now|can you|could you|would you|will you|i want you to|i'd like you to|i'd like(?= .+ on )|i want(?= .+ on ))\b[, ]*)+(?=\S)"#)
        cut(#"[ ,]*(?:\b(?:please|for me)\b[ .!?]*)+$"#)
        cut(#"[.!?]+$"#)
        return text.isEmpty ? request : text
    }

    // “worklane website”, “clipvale in Kestrel”.
    static func site(_ text: String) -> (name: String, place: String?) {
        var name = text, place: String?
        if let found = text.range(of: #" (?:in|on|using|with) (?:the |my |a )?(?:"# + Known.browser + ")(?: browser)?$", options: [.regularExpression, .caseInsensitive]) {
            let said = String(text[found])
            place = Dialog.choice(said, Known.browsers)?.lowercased() ?? "browser"
            name = String(text[..<found.lowerBound])
        }
        name = name.replacingOccurrences(of: #"^(?:the |my )|(?: website| site| page| app| dot com|\.com)$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return (name, place)
    }

    static func ask(_ pending: Pending, screens: [String] = []) -> String {
        switch pending {
        case .site(let name, let url, let browsers, _):
            let what = url == nil ? "search the web for it" : "open the website"
            let names = browsers.prefix(3).map(short)
            return "I can't find an app called \(name). Should I \(what)"
                + (names.count > 1 ? " in \(either(names))?" : "?")
        case .search(_, let app, _):
            return "Where should I search: on the internet" + (app.isEmpty ? "?" : " or in \(short(app))?")
        case .message: return "What should I say?"
        case .post: return "What should the post be about?"
        case .play: return "Where should I play it?"
        case .room(let room, _): return "In which \(room.kind)?"
        case .remember: return "What should I remember?"
        case .fix(let inner): return ask(inner, screens: screens)
        case .window(nil, _, let apps):
            return "Which window should I move: \(either(apps.count > 5 ? apps.prefix(4).map(short) + ["another one"] : apps.map(short)))?"
        case .window(let app?, _, _):
            let name = app.isEmpty ? "it" : short(app)
            return screens.count > 1
                ? "Where should I move \(name): the \(either(screens)) screen?"
                : "Where should I move \(name): the left half, the right half, or the full screen?"
        }
    }

    static func searchHere(_ query: String, _ app: String, _ rest: String?) -> String {
        rest ?? "Search for \(query) " + (app == "this page" ? "on this page" : "in \(app)")
    }

    static func either(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " or " + names.last!
    }

    static func short(_ app: String) -> String {
        for end in [" Browser", " Creator Studio"] where app.hasSuffix(end) { return String(app.dropLast(end.count)) }
        return app
    }

    // The one name that's in the answer: “the Kestrel one”.
    static func choice(_ answer: String, _ names: [String]) -> String? {
        let said = Set(Policy.words(answer)), joined = Policy.words(answer).joined()
        let fits = names.filter {
            let words = Policy.words(short($0))
            return !words.isEmpty && (Set(words).isSubset(of: said) || (words.joined().count > 3 && joined.contains(words.joined())))
        }
        // “Notes Pro” also has “Notes” in it.
        let longest = fits.map { short($0).count }.max()
        let best = fits.filter { short($0).count == longest }
        if best.count == 1 { return best[0] }
        // People leave out the maker's name.
        let last = fits.isEmpty ? names.filter { name in Policy.words(short(name)).count > 1 && Policy.words(short(name)).last.map { $0.count > 3 && said.contains($0) } == true } : []
        return last.count == 1 ? last[0] : nil
    }

    static func place(_ answer: String) -> String? {
        let words = Policy.words(answer)
        let known: Set<String> = ["left", "right", "top", "bottom", "middle", "center", "other", "next", "main", "laptop", "external", "second", "first", "third", "dell", "fill", "full", "maximize", "1", "2", "3"]
        guard words.count <= 9, !Set(words).isDisjoint(with: known) else { return nil }
        return words.filter { !["please", "put", "move", "it", "to", "on", "the"].contains($0) }.joined(separator: " ")
    }

    // “move window”: neither which one nor where to.
    static func vagueMove(_ text: String) -> (app: String?, place: String?)? {
        let verb = #"^(?:move|shift|drag) "#
        guard let start = text.range(of: verb, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var rest = String(text[start.upperBound...])
        var place: String?
        if let to = rest.range(of: #" (?:over )?(?:to|onto|on) .+$"#, options: [.regularExpression, .caseInsensitive]) {
            place = Dialog.place(String(rest[to]))
            if place == nil { return nil }
            rest = String(rest[..<to.lowerBound])
        }
        let lower = rest.lowercased()
        if ["window", "the window", "a window", "my window", "one window", "windows", "some window", "the app", "an app"].contains(lower) { return (nil, place) }
        if place != nil { return nil }  // Complete. The normal command does it.
        if ["this", "it", "this window", "the current window", "current window", "the front window"].contains(lower) { return ("", nil) }
        let words = Policy.words(rest).filter { !["the", "my", "window", "app"].contains($0) }
        return words.isEmpty || words.count > 3 ? nil : (words.joined(separator: " "), nil)
    }
}

@MainActor extension Agent {
    func run(_ said: String) async throws -> Ending {
        trouble = ""
        acted = 0; playing = false
        do {
            // A message may say anything, also “remember that …”.
            var command = Memory.command(said)
            if case .message(let letter, _)? = pending, letter.who != nil, letter.app != nil {
                switch command { case .fact, .keep: command = nil; default: break }
            }
            if let command = command { return remember(command) }
            let waiting = pending
            pending = nil
            var rest: String?
            if let waiting = waiting {
                switch try await answer(waiting, said) {
                case .done(let ending): return keep(said, short(ending, "do it"))
                case .run(let request): return short(try await work(request, opened: false), request)
                case .goOn(let request): rest = request
                case .somethingElse: break
                }
            }
            if rest == nil { memory.recent = [] }
            if rest == nil, let ending = try await clarify(Dialog.plain(said)) { return keep(said, short(ending, said)) }
            if let rest = rest, let post = Dialog.post(rest) { return keep(said, short(try await publish(post, opened: true), said)) }
            return short(try await work(rest ?? said, opened: rest != nil), said)
        } catch let problem as Problem where problem.kind == .stuck {
            trouble = problem.message
            return keep(nil, .question("I couldn't work that out. Can you say it another way, or tell me where to find it?"))
        }
    }

    private func short(_ ending: Ending, _ said: String) -> Ending {
        guard case .finished(let text) = ending else { return ending }
        return .finished(Dialog.brief(text, said, acted: acted > 0))
    }

    // So that the model knows what was said before.
    func keep(_ said: String?, _ ending: Ending) -> Ending {
        if let said = said { history.append(Message(role: "user", content: "Request: \(said)")) }
        switch ending {
        case .finished(let text), .question(let text): history.append(Message(role: "assistant", content: text))
        }
        return ending
    }

    // Asks when something's missing, instead of picking for you.
    func clarify(_ text: String) async throws -> Ending? {
        if Dialog.undo(text) { return try await undo() }
        // “… with the trips skill”: then that decides how it's done.
        if (skillList().map(\.name) + toolList().map(\.connector)).contains(where: { Skills.names($0, in: text) }) { return nil }
        if let move = Dialog.vagueMove(text) {
            let now = await hands.arrangement()
            var app = move.app
            if let name = app, !name.isEmpty {
                guard let known = Dialog.choice(name, now.apps) else { return nil }
                app = known
            }
            if app == nil, now.apps.count == 1 { app = now.apps[0] }
            if app == nil, now.apps.isEmpty { return .finished("There's no open window I can move.") }
            return try await arrange(app, move.place, now)
        }
        if Dialog.asksWhatsOpen(text) {
            let apps = try await look().openApps, shown = await hands.arrangement().apps
            let all = shown.isEmpty ? apps : shown
            return .finished(all.isEmpty ? "No app has a window open." : Dialog.either(all).replacingOccurrences(of: " or ", with: " and ") + ".")
        }
        if let way = Dialog.scroll(text) {
            // “Scroll in Notes” names it. Else it's about what we were talking about.
            if let name = way.place {
                if let app = Dialog.choice(name, try await look().openApps) { _ = await hands.bring(app, in: app); topic = Topic(name: app, app: app, at: now()) }
                else if let topic = topic, name.lowercased().contains(topic.name.lowercased()) { await backToTopic() }
                else { _ = try await perform(Step("open", app: name, effect: "none"), try await look()); await hands.settle() }
            } else { await backToTopic() }
            return try await scroll(down: way.down, slowly: way.slowly)
        }
        // “Find … on …”, for a website that you have notes on.
        if let words = text.range(of: #"^(?:search|find|look up) "#, options: [.regularExpression, .caseInsensitive]), let joint = text.range(of: " on ", options: [.backwards, .caseInsensitive]), words.upperBound < joint.lowerBound {
            var place = String(text[joint.upperBound...]), named: String?
            var what = String(text[words.upperBound..<joint.lowerBound])
            if let browser = place.range(of: #" (?:in|on|using) (?:"# + Known.browser + ")(?: browser)?$", options: [.regularExpression, .caseInsensitive]) { named = Dialog.choice(String(place[browser]), hands.browsers()); place = String(place[..<browser.lowerBound]) }
            if what.lowercased().hasPrefix("for ") { what = String(what.dropFirst(4)) }
            if Dialog.play(text) == nil, notes(on: place)?.search != nil, !what.isEmpty { return try await search(what, place, in: named, rest: nil) }
        }
        if let wanted = Dialog.play(text) { return try await play(wanted) }
        if let room = Dialog.room(text), let ending = try await self.room(room) { return ending }
        if let letter = Dialog.letter(text) { return try await write(letter) }
        if let post = Dialog.post(text) { return try await publish(post) }
        let (job, rest) = Dialog.firstJob(text)
        if var wanted = Dialog.search(in: job) {
            // “… on Gandhi” is what you look for. “… on” a shop's name is where.
            if let name = wanted.site {
                if app(name) != nil, wanted.joint == "in" { return nil }  // “Search for milk in Notes” is for that app.
                let real = app(name) != nil || Known.sites[Known.key(name)] != nil
                let sure: Bool
                if real { sure = true } else if wanted.joint == "in", think == nil { sure = false } else { sure = await isSite(name, job) }
                if !sure { wanted = Dialog.Search(query: wanted.whole, place: wanted.browser, browser: wanted.browser, whole: wanted.whole) }
            }
            if let place = wanted.site ?? wanted.place { return try await search(wanted.query, place, in: wanted.browser, rest: rest) }
            let front = try await look()
            // “Search all files for …” in VS Code, and “search for x in Notes”, are for that app.
            if Shortcut.editor(text, front) != nil { return nil }
            if front.openApps.contains(where: { app in text.lowercased().hasSuffix(" in " + app.lowercased()) }) { return nil }
            let browser = Skills.isBrowser(front)
            let asked = Pending.search(query: wanted.query, app: browser ? "this page" : front.app, rest: rest)
            let key = "search:" + (browser ? "this page" : front.app)
            if let before = memory[key] {
                memory.used(key)
                if before == "here" { return try await work(Dialog.searchHere(wanted.query, browser ? "this page" : front.app, rest), opened: false) }
                let ending = try await search(wanted.query, before, in: nil, rest: rest)
                if rest == nil { pending = .fix(asked) }
                return ending
            }
            pending = asked
            return .question(Dialog.ask(asked).replacingOccurrences(of: "or in this page", with: "or on this page"))
        }
        let lower = text.lowercased()
        guard let verb = ["open ", "launch ", "start ", "go to "].first(where: lower.hasPrefix) else { return nil }
        var name = String(text.dropFirst(verb.count))
        var more: String?
        if let end = [" and ", " then ", ", "].compactMap({ name.range(of: $0, options: .caseInsensitive) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            more = text
            name = String(name[..<end.lowerBound])
        }
        let site = Dialog.site(name)
        guard Policy.webPage(name) == nil else { return nil }
        if let place = site.place {
            let browser = hands.browsers().first { $0.lowercased().contains(place) }
            progress("Opening \(site.name)…")
            guard let url = await website(site.name) else { return try await askSite(site.name, more) }
            _ = try await go(url, in: browser, as: site.name)
            acted += 1
            guard let rest = more else { return .finished("Opened \(site.name)" + (browser.map { " in \(Dialog.short($0))." } ?? ".")) }
            await hands.settle()
            return try await work(rest, opened: true)
        }
        // The app may exist. Opening it tells. And “the invoice” isn't a website.
        guard let rest = more, app(site.name) == nil, site.name.lowercased() == name.lowercased().replacingOccurrences(of: " website", with: ""),
            Agent.isName(site.name, try await look()), await isSite(site.name, "open \(site.name)") else { return nil }
        do { _ = try await hands.open(site.name) } catch let problem as Problem where problem.kind == .noApp {
            return try await askSite(site.name, rest)
        }
        await hands.settle()
        return try await work(rest, opened: true)
    }

    func askSite(_ name: String, _ rest: String?) async throws -> Ending? {
        let site = Dialog.site(name), url = await website(site.name)
        let asked = Pending.site(name: site.name, url: url, browsers: hands.browsers(), rest: rest)
        // You said before which browser you want.
        if let url = url, browser != nil {
            memory.used("browser")
            progress("Opening \(site.name)…")
            _ = try await go(url, as: site.name)
            acted += 1
            if let rest = rest { await hands.settle(); return try await work(rest, opened: true) }
            pending = .fix(asked)
            return .finished("Done.")
        }
        pending = asked
        return .question(Dialog.ask(asked))
    }

    func arrange(_ app: String?, _ place: String?, _ now: (apps: [String], screens: [String])) async throws -> Ending {
        guard let app = app, let place = place else {
            let asked = Pending.window(app: app, place: place, apps: now.apps)
            pending = asked
            return .question(Dialog.ask(asked, screens: now.screens))
        }
        progress("Moving the window…")
        let result = try await hands.window(app, to: place)
        acted += 1
        return .finished(result)
    }

    // run: a new request in other words. goOn: what it needed is open now.
    enum Reply { case done(Ending), run(String), goOn(String), somethingElse }

    // Your answer to its question. Anything that isn't an answer is a new request.
    func answer(_ waiting: Pending, _ said: String) async throws -> Reply {
        let text = Dialog.plain(said), words = Policy.words(said)
        let short = words.count <= 9
        let no = Consent.answer(said) == false && words.count <= 6 || ["never mind", "nevermind", "forget it", "leave it"].contains(words.joined(separator: " "))
        switch waiting {
        case .remember:
            if no { return .done(.finished("OK.")) }
            return .done(remember(.keep(said.trimmingCharacters(in: CharacterSet(charactersIn: " .")))))
        case .fix(let inner):
            // “No, in Kestrel.” Anything else is a new request.
            guard short, let start = words.first, ["no", "not", "actually", "in", "on", "instead", "use", "wrong", "नहीं"].contains(start) else { return .somethingElse }
            let rest = said.replacingOccurrences(of: #"^(?:(?:no|not there|not that|actually|instead|wrong|नहीं)\b[ ,.!]*)+"#, with: "", options: [.regularExpression, .caseInsensitive])
            if rest.isEmpty {
                pending = inner
                return .done(.question(Dialog.ask(inner)))
            }
            guard Consent.answer(rest) == nil else { return .somethingElse }
            return try await answer(inner, rest)
        case .message(let letter, let options): return try await answer(letter, options, said)
        case .post(let post): return try await answer(post, said)
        case .play(let play, let options): return try await answer(play, options, said)
        case .room(let room, let from): return try await answer(room, from, said)
        case .search(let query, let app, let rest):
            if no { return .done(.finished("OK.")) }
            guard short, !["open", "launch", "scroll", "move", "search"].contains(words.first ?? "") else { return .somethingElse }
            let all = Set(words)
            let browser = Dialog.choice(said, hands.browsers())
            if browser != nil || !all.isDisjoint(with: Dialog.internet) || Consent.answer(said) == true {
                if let browser = browser { memory.learn("browser", browser) }
                memory.learn("search:" + app, "internet")
                return .done(try await search(query, "internet", in: browser, rest: rest))
            }
            if !all.isDisjoint(with: ["here", "this", "page", "app"]) || Dialog.choice(said, [app]) != nil {
                memory.learn("search:" + app, "here")
                return .run(Dialog.searchHere(query, app, rest))
            }
            // The name of another open app.
            if let other = Dialog.choice(said, await hands.arrangement().apps) { return .run("Open \(other) and search for \(query)") }
            let name = text.replacingOccurrences(of: #"^(?:on|in) (?:the )?"#, with: "", options: [.regularExpression, .caseInsensitive])
            if Policy.words(name).count <= 3, await website(name) != nil {
                memory.learn("search:" + app, name.lowercased())
                return .done(try await search(query, name, in: nil, rest: rest))
            }
            return .somethingElse
        case .site(let name, let url, let browsers, let rest):
            let chosen = short ? Dialog.choice(said, browsers) : nil
            if chosen == nil, no { return .done(.finished("OK, I left it.")) }
            // “Open Kestrel” is a new request. “Open it in Kestrel” isn't.
            if let verb = words.first, ["open", "launch", "start"].contains(verb), Set(words).isDisjoint(with: ["it", "in"]) { return .somethingElse }
            let anywhere = ["any", "anyone", "either", "browser", "website", "default", "whichever", "both", "first"]
            guard chosen != nil || Consent.answer(said) == true || (short && !Set(words).isDisjoint(with: anywhere)) else { return .somethingElse }
            let browser = chosen ?? browsers.first
            progress("Opening \(name)…")
            if let url = url { _ = try await go(url, in: browser, as: name) } else { _ = try await lookUp(name, in: browser) }
            acted += 1
            if let chosen = chosen { memory.learn("browser", chosen) }
            if let rest = rest { await hands.settle(); return .goOn(rest) }
            return .done(.finished("Opened \(name)" + (browser.map { " in \(Dialog.short($0))." } ?? ".")))
        case .window(let app, let place, let apps):
            if no { return .done(.finished("OK, I left it.")) }
            guard short, Shortcut.windows(text) == nil, !["open", "launch", "start", "close", "what", "how"].contains(Policy.words(text).first ?? "")
            else { return .somethingElse }
            let here = ["this", "this one", "this window", "the front one", "front", "current", "the current one", "it"]
            var chosen = app ?? Dialog.choice(said, apps)
            if chosen == nil, here.contains(text.lowercased()) { chosen = "" }
            // The window's name must not be read as a place, nor the other way round.
            let own = Set(Policy.words(Dialog.short(chosen ?? "")))
            let where_ = place ?? Dialog.place(words.filter { !own.contains($0) && $0 != "one" }.joined(separator: " "))
            guard chosen != app || where_ != place else { return .somethingElse }
            return .done(try await arrange(chosen, where_, (apps, await hands.arrangement().screens)))
        }
    }
}
