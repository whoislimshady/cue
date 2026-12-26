// How to work in a kind of app. Only the one that fits goes to the AI, because each line
// costs time. For pages and players it also says where the useful controls are now. If a
// button has another name than expected, it's told to look for another way.
import Foundation

enum Recipes {
    static var on = true  // Off to compare, in the tests.
    static func isBrowser(_ screen: Screen) -> Bool { Known.browserIDs.contains(screen.bundle) }

    static func text(_ screen: Screen, _ request: String = "") -> String {
        let hint: String
        switch screen.bundle {
        case "com.apple.calculator":
            hint = "Don't press the digits. Use type with the whole sum and no id, such as \"12*7=\". The result is in Text."
        case "com.apple.finder":
            hint = "The open folder is “\(screen.window)”. The rows are what's in it."
        case "com.apple.mail":
            hint = "To answer a mail, select its row first, then press Reply, then type in the message. New Message is only for a new mail. Return only makes a new line there. A mail is sent only by pressing Send. If the owner doesn't want it sent, use done and leave the draft open."
        case "com.microsoft.VSCode":
            hint = "For any command, press shift+cmd+p, then use type with its name and \"enter\":true. cmd+p opens a file by name."
        default:
            if isBrowser(screen) {
                hint = "The page's title is “\(screen.window)”. To go to a website, use open with its address in app. The menu bar belongs to the browser: for anything on the page, press the page's own buttons, checkboxes and popups."
                    + (screen.pageMissing ? " The page itself can't be read now. If you need it, say so. Don't guess what's on it." : on ? page(screen) : "")
            } else if on, let known = other(screen) { hint = known } else { return "" }
        }
        return "\nAbout this app: " + hint
    }

    // What's on this page, whatever website it is.
    static func page(_ screen: Screen) -> String {
        let items = screen.items.filter { !Agent.isAddress($0) && $0.enabled }
        func words(_ item: Item) -> Set<String> { Set(Policy.words(item.name)) }
        func ids(_ list: [Item]) -> String { list.prefix(8).map { "\($0.id)" }.joined(separator: ", ") }
        var parts: [String] = []
        if let box = Agent.searchBox(screen) { parts.append("its search box is \(box.id)") }
        let fields = items.filter { (Policy.isText($0) && !Policy.isSearch($0)) || $0.kind == "popup" || $0.kind == "checkbox" }
        let ends = items.last { ["button"].contains($0.kind) && !words($0).isDisjoint(with: ["submit", "send", "save", "register", "continue", "apply", "post", "publish", "confirm"]) }
        if fields.count > 1 {
            // The button can have any name, such as “Count me in”.
            let near = items.filter { $0.kind == "button" && !$0.name.isEmpty && $0.section == fields[0].section && !$0.section.isEmpty }
            parts.append("the fields to fill in are \(ids(fields)). Fill in each field once" + (ends.map { ", and then \($0.id) “\($0.name)” finishes it" }
                ?? (near.isEmpty ? "" : ", and then the form isn't done until you press the button that hands it in: one of " + near.prefix(4).map { "\($0.id) “\($0.name)”" }.joined(separator: ", "))))
        }
        if let sort = items.first(where: { $0.kind == "popup" && !words($0).isDisjoint(with: ["sort", "order"]) }) { parts.append("\(sort.id) sorts the list: use type on it to compare prices or ratings") }
        if let cart = items.first(where: { ["link", "button"].contains($0.kind) && !words($0).isDisjoint(with: ["cart", "basket", "bag"]) && words($0).isDisjoint(with: ["add", "remove"]) }) { parts.append("\(cart.id) opens the cart") }
        if let new = items.first(where: { ["button", "link"].contains($0.kind) && $0.name.range(of: #"^(?:start|create|write|new|compose)\b.{0,20}(?:post|story|message)?$"#, options: [.regularExpression, .caseInsensitive]) != nil }) { parts.append("\(new.id) “\(new.name)” starts writing something new") }
        if let play = items.first(where: { $0.kind == "button" && ["play", "pause"].contains(Policy.words($0.name).first ?? "") }) { parts.append("\(play.id) “\(play.name)” controls the player") }
        guard !parts.isEmpty else { return "" }
        return " On this page, " + parts.joined(separator: "; ") + ". If a button you expect is missing, look for one with a similar meaning, scroll, or use the page's search."
    }

    // Other kinds of apps, told apart by what's in them.
    private static func other(_ screen: Screen) -> String? {
        func has(_ names: String...) -> Item? { screen.items.first { item in ["button", "text field", "text area", "tab", "row", "link"].contains(item.kind) && names.contains { item.name.lowercased().hasPrefix($0) } } }
        if has("play", "pause") != nil, let box = Agent.searchBox(screen) ?? has("search") { return "It plays music or video. To play something, search for it with \(box.id) first, then press the best result. It plays when there's a Pause button." }
        if let box = Agent.promptField(screen), !Policy.messengers.contains(screen.bundle) { return "It's a chat. The older chats are in the list at the side. You write in \(box.id). Return or Send sends it, and the owner is asked first." }
        if let new = has("new event") { return "It's a calendar. Read the days in Text. \(new.id) makes a new event: then fill in its title, day and time, and press Add or Save." }
        if let new = has("new note", "new reminder", "new item", "new task") { return "\(new.id) “\(new.name)” starts a new one, and then you type it. To change or delete one, select its row first." }
        return nil
    }
}
