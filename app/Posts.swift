// “Create a post about X on Worklane”: open the site, start a post, write it, and ask
// before it goes out. The steps are always the same, so code does them. The AI only
// writes the words.
import Foundation

extension Dialog {
    struct Post: Equatable, Sendable {
        var site: String?  // Its name, as you said it.
        var asked = ""  // What you said. “… on Monday” isn't a website.
        var browser: String?
        var about: String?
        var body: String?
        var draft = false  // “but don't post it”
    }

    static func post(_ request: String, site named: Bool = true) -> Post? {
        var text = " " + request.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")), post = Post()
        post.asked = request
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        func cut(_ pattern: String) -> String? {
            guard let found = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let part = String(text[found])
            text.removeSubrange(found)
            return part.trimmingCharacters(in: .whitespaces)
        }
        guard has(#"^ (?:create|write|make|draft|publish|share|do|start|prepare|put)\b[^.:]{0,40}?\bpost\b(?!-)"#) || has(#"^ post\b.*\b(?:on|to|about|saying)\b"#) else { return nil }
        post.draft = has("^ draft ")
        if cut(#"[,.]? (?:but |and )?(?:don'?t|do not|without) (?:post|publish|send|posting|publishing|sending)(?:ing)?(?: it)?(?: yet)?$"#) != nil { post.draft = true }
        let browser = #" (?:in|on|using|with) (?:the |my )?(?:"# + Known.browser + ")(?: browser)?"
        func name(_ part: String) -> String { part.replacingOccurrences(of: #"^,? ?(?:on|to|for) (?:my )?"#, with: "", options: [.regularExpression, .caseInsensitive]) }
        func ends() {
            if let part = cut(browser + "$") { post.browser = Dialog.choice(part, Known.browsers)?.lowercased() }
            if named, post.site == nil, let part = cut(#",? (?:on|to|for) (?!the |a |an )(?:my )?[\w.]+(?: in)?$"#) { post.site = name(part) }
        }
        ends()
        if let part = cut(#"(?:,? (?:saying|that says|with the text|which says)(?: that)?|:) .+$"#) {
            post.body = part.replacingOccurrences(of: #"^,? ?(?:saying|that says|with the text|which says|:)(?: that)? ?"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: CharacterSet(charactersIn: " “”\"'"))
        }
        ends()
        if let part = cut(#" (?:about|on the topic of"# + (named ? "" : "|on") + #") .+$"#) {
            var topic = part.replacingOccurrences(of: #"^(?:about|on the topic of|on) "#, with: "", options: [.regularExpression, .caseInsensitive])
            topic = topic.trimmingCharacters(in: .whitespaces)
            post.about = topic
        }
        ends()
        // “Write a Worklane post”
        if named, post.site == nil, let part = cut(#"^ ?(?:create|write|make|draft|publish|share|do|start|prepare|put)(?: an?| the| my)? (?!new |short |long |quick |nice |good |blog |social |small )[\w.]+(?= post\b)"#), let last = part.split(separator: " ").last,
            !["a", "an", "the", "my", "new", "post"].contains(last.lowercased()), part.contains(" ") { post.site = String(last) }
        // “Write a post in Notes” is for that app.
        if post.site == nil, has(#" (?:in|on|to) (?!the internet)\w+$"#) { return nil }
        return post
    }

    static func said(_ post: Post) -> String {
        "\(post.draft ? "draft a" : "create a") post" + (post.site.map { " on \($0)" } ?? "") + (post.body.map { " saying \($0)" } ?? " about \(post.about ?? "")")
    }
}

extension Agent {
    static let writer = """
        You write a social media post for its owner, who will read it before it goes out. Reply with one JSON object: \
        {"action":"done","effect":"none","say":"the whole post"}
        Write 2 to 5 plain sentences, in the first person and in the language of the request. Start with the point. \
        Never invent facts: no numbers, names, dates, customers, results or experiences that the owner didn't give. \
        No hashtags, emojis or markdown, unless asked. No introduction such as “Here's your post”.
        """

    func publish(_ wanted: Dialog.Post, opened: Bool = false) async throws -> Ending {
        var post = wanted
        // “A post on gardening”, “… saying we open on Monday”: that's no website.
        if let site = post.site, !post.asked.isEmpty {
            if await !isSite(site, post.asked), let other = Dialog.post(post.asked, site: false) { post = other }
            post.asked = ""
        }
        func ask(_ text: String) -> Ending { pending = .post(post); return .question(text) }
        guard let site = post.site else { return ask("Where should I post it? Name the website.") }
        guard post.body != nil || post.about != nil else { return ask("What should the post be about?") }
        // The page: where we were, or a new one.
        guard let url = await website(site) else {
            post.site = nil
            return ask("I can't find \(site). Where should I post it?")
        }
        if !opened {
            let named = post.browser.flatMap { name in hands.browsers().first { $0.lowercased().contains(name) } }
            await backToTopic()
            let front = try await look()
            let there = Skills.isBrowser(front) && front.window.lowercased().contains(site.lowercased()) && (named == nil || named == front.app)
            if !there {
                guard named != nil || browser != nil || hands.browsers().count < 2 else {
                    if let ending = try await askSite(site, Dialog.said(post)) { return ending }
                    throw Problem("I can't find a browser.")
                }
                progress("Opening \(site)…")
                _ = try await go(url, in: named, as: site)
            }
        }
        if post.body == nil {
            progress("Writing the post…")
            guard let think = think else { throw Problem("To write a post, I need the AI model. Or tell me the exact words.") }
            let reply = try await think([Message(role: "system", content: Agent.writer), Message(role: "user", content: "A \(site) post about: \(post.about ?? "")" + (await skills(for: "\(site) post about \(post.about ?? "")").text))],
                Set(Step.actions).subtracting(["done"]))
            let words = ((try? Step.parse(reply))?.say ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \n“”\""))
            guard words.count > 20 else { return ask("I couldn't write that. What exactly should it say?") }
            post.body = words
        }
        let body = (post.body ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        func field(_ screen: Screen) -> Item? {
            let all = screen.items.filter { Policy.isText($0) && !Policy.isSearch($0) }
            return all.first { !Set(Policy.words($0.name)).isDisjoint(with: ["creating", "post", "share", "status"]) && !Policy.words($0.name).contains("comment") }
                ?? all.first { item in ["talk about", "what's happening", "what’s happening", "on your mind"].contains { item.name.lowercased().contains($0) } }
        }
        // A page takes a while. Whatever is in the way, such as a sign-in, stops it.
        var screen = try await look(), pressed = false
        for _ in 0..<16 where field(screen) == nil {
            if !pressed, screen.app != "", let start = screen.items.first(where: { ["button", "link"].contains($0.kind) && ["start a post", "create a post", "create post", "new post", "write a post", "compose", "compose new post"].contains($0.name.lowercased()) }) {
                _ = try await hands.press(start.id)
                pressed = true
            }
            try await Task.sleep(nanoseconds: scrollPause / 2)
            await hands.settle()
            screen = try await look()
        }
        guard Skills.isBrowser(screen), let box = field(screen) else {
            throw Problem("I opened \(site), but I can't find where to write a post. Are you signed in?")
        }
        func same(_ a: String, _ b: String) -> Bool { Policy.words(a).joined().contains(Policy.words(b).joined()) }
        guard box.value.isEmpty || same(box.name, box.value) || same(box.value, "What do you want to talk about") else {
            throw Problem("There's a draft on \(site) already, so I wrote nothing.")
        }
        _ = try await hands.type(body, into: box.id)
        await hands.settle()
        screen = try await look()
        guard let typed = field(screen), same(typed.value, body) else { throw Problem("I couldn't write the post properly. Nothing was posted.") }
        acted += 1
        if post.draft { return .finished("The draft is ready on \(site). I didn't post it.") }
        guard await approve(Policy.Question(text: "Post this on \(site)?\n\(body)", always: true)) != .no else {
            return .finished("OK, I didn't post it. The draft is still open.")
        }
        try Task.checkCancellation()
        // Look again: only the button of this same draft.
        screen = try await look()
        guard let now = field(screen), same(now.value, body),
            let button = screen.items.last(where: { $0.kind == "button" && $0.enabled && ["post", "publish", "share", "share now"].contains($0.name.lowercased()) })
        else { throw Problem("The draft changed or I can't find the Post button, so I posted nothing.") }
        _ = try await hands.press(button.id)
        await hands.settle()
        lastDone = .sent
        return .finished("Posted.")
    }

    func answer(_ waiting: Dialog.Post, _ said: String) async throws -> Reply {
        var post = waiting
        let words = Policy.words(said)
        if Consent.answer(said) == false && words.count <= 4 || ["never mind", "nevermind", "forget it", "leave it"].contains(words.joined(separator: " ")) { return .done(.finished("OK.")) }
        if ["open", "launch", "scroll", "search", "move", "close", "play"].contains(words.first ?? "") { return .somethingElse }
        if post.site == nil {
            let name = Dialog.plain(said).replacingOccurrences(of: #"^(?:on |to |in |it's |the )+"#, with: "", options: [.regularExpression, .caseInsensitive])
            guard words.count <= 5 else { return .somethingElse }
            guard await website(name) != nil else {
                pending = .post(post)
                return .done(.question("I can't find \(name). Where should I post it?"))
            }
            post.site = name
        } else if let words = said.range(of: #"^(?:it should |just )?(?:say|saying|write)(?: that)? "#, options: [.regularExpression, .caseInsensitive]) {
            post.body = String(said[words.upperBound...])
        } else {
            post.about = said.replacingOccurrences(of: #"^(?:it's |make it |it should be )?(?:about|on) "#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return .done(try await publish(post))
    }
}
