// What's on this Mac, found out while it runs. No browser, website or service is named
// in this code: the browsers and chat apps are the ones you have, and a website is
// looked up under the name you say.
import Foundation

enum Known {
    static var browsers: [String] = []  // By name. The one you use comes first.
    static var browserIDs: Set<String> = []
    static var messengers: [String] = []
    static var chatIDs: Set<String> = []  // Return sends something in these.
    static var sites: [String: URL] = [:]  // The websites found since Cue started.

    static func pattern(_ names: [String]) -> String {
        let all = names.flatMap { [$0.lowercased(), Dialog.short($0).lowercased()] }
        return Array(Set(all)).sorted { ($0.count, $0) > ($1.count, $1) }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
    }
    static var browser: String { (browsers.isEmpty ? "" : pattern(browsers) + "|") + "web browser|browser" }
    static var messenger: String { (messengers.isEmpty ? "" : pattern(messengers) + "|") + "messages|imessage" }

    static func key(_ name: String) -> String { Policy.words(name).joined() }
}

@MainActor extension Agent {
    // The address of a website you named. It's a guess that was checked: it has to answer.
    func website(_ name: String) async -> URL? {
        let key = Known.key(name)
        guard !key.isEmpty else { return nil }
        if let page = Policy.webPage(name.lowercased()) { return page }
        if let page = Known.sites[key] { return page }
        var latin = name
        if Dialog.isHindi(name), let think = think, let reply = try? await think([Message(role: "system", content:
            "Write the name of a website or app in Latin letters, as the brand itself does. Reply with one JSON object: {\"action\":\"done\",\"effect\":\"none\",\"say\":\"the name\"}"),
            Message(role: "user", content: name)], Set(Step.actions).subtracting(["done"])), let say = (try? Step.parse(reply))?.say, Policy.words(say).count <= 3 { latin = say }
        guard let page = await hands.website(latin) else { return nil }
        Known.sites[key] = page
        return page
    }

    static let judge = """
        A request to a Mac assistant ends with “on …” or names something to search in. Is that name a website or app where \
        it should be done, or is it part of the topic or title? Reply with one JSON object: \
        {"action":"done","effect":"none","say":"place"} or {"action":"done","effect":"none","say":"topic"}
        A day, a person, a city or a common thing is a topic. A brand, service, shop or website is a place, also one that you \
        don't know: a name that's no ordinary word, after something that's complete without it, is a place.
        Examples: “play Blue Lagoon on Vidora”, the name Vidora: place. “play Dancing on Ice”, the name Ice: topic. \
        “search for books on Einstein”, the name Einstein: topic. “search for shoes on Kartly”, the name Kartly: place.
        """

    // “… on Gandhi” is a topic, “… on” a shop's name is a place. Many words are also
    // the name of some website, so the AI looks at the whole request.
    func isSite(_ name: String, _ request: String) async -> Bool {
        if Known.sites[Known.key(name)] != nil || Policy.webPage(name.lowercased()) != nil { return true }
        guard Policy.words(name).count <= 3, await website(name) != nil else { return false }
        guard let think = think, let reply = try? await think([Message(role: "system", content: Agent.judge),
            Message(role: "user", content: "Request: \(request)\nThe name: \(name)")], Set(Step.actions).subtracting(["done"])),
            let say = (try? Step.parse(reply))?.say else { return true }
        let topic = say.lowercased().contains("topic")
        if topic { Known.sites[Known.key(name)] = nil }
        return !topic
    }

    // An installed app, by its whole name.
    func app(_ name: String) -> String? {
        let wanted = Policy.words(name)
        return hands.apps().first { Policy.words($0) == wanted || Policy.words(Dialog.short($0)) == wanted }
    }

    // MARK: Inside a website or an app

    nonisolated static func isAddress(_ item: Item) -> Bool {
        let name = item.name.lowercased()
        return name.contains("address") || name.contains("smart search")
    }
    nonisolated static func searchBox(_ screen: Screen) -> Item? {
        let fields = screen.items.filter { Policy.isText($0) && !isAddress($0) && $0.enabled }
        return fields.first { $0.isSearch || !Set(Policy.words($0.name)).isDisjoint(with: ["search", "find", "खोजें"]) }
            ?? fields.first { $0.name.range(of: #"what do you want to|looking for|titles, people"#, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    // Opens a page and waits until it's there, so that nothing happens on the page before it.
    func arrive(_ open: () async throws -> Void) async throws {
        let before = (try? await look())?.fingerprint
        try await open()
        for _ in 0..<12 {
            await hands.settle()
            if let now = try? await look(), now.fingerprint != before, !now.items.isEmpty { return }
            try await Task.sleep(nanoseconds: scrollPause / 4)
        }
    }

    // Uses the page's own search, as you would. Nil if there's none.
    func searchInside(_ query: String) async throws -> Screen? {
        var screen = try await look(), pressed = false, keyed = false
        for turn in 0..<16 {
            try Task.checkCancellation()
            if let box = Agent.searchBox(screen) {
                _ = try await hands.type(query, into: box.id)
                await hands.settle()
                let typed = try await look()
                _ = try await hands.key("return")
                for _ in 0..<12 {
                    await hands.settle()
                    let now = try await look()
                    if now.fingerprint != typed.fingerprint, !now.items.isEmpty, now.window != "Loading" { return now }
                    try await Task.sleep(nanoseconds: scrollPause / 5)
                }
                return try await look()
            }
            // Often there's only a magnifier to press first.
            if !pressed, let start = screen.items.first(where: { ["button", "link", "tab", "row"].contains($0.kind) && Policy.words($0.name).first == "search" && $0.name.count < 30 }) {
                _ = try await perform(Step("press", id: start.id, effect: "none"), screen)
                pressed = true
            } else if turn > 5, !keyed, !Recipes.isBrowser(screen) {
                _ = try await hands.key("cmd+f")
                keyed = true
            }
            await hands.settle()
            try await Task.sleep(nanoseconds: scrollPause / 4)
            screen = try await look()
        }
        return nil
    }
}
