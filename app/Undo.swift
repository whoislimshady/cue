// “Undo that”, and “forget that”.
import Foundation

enum LastDone: Equatable, Sendable { case nothing, edit(app: String), toggle(name: String, app: String), window, opened(String), sent, paid }

extension Dialog {
    static func undo(_ text: String) -> Bool {
        text.range(of: #"^(?:(?:no,? )?undo(?: (?:that|it|this|the last (?:thing|one|step|change)))?|take (?:that|it) back|(?:इसे |उसे |यह )?(?:वापस करो|पहले जैसा करो|अनडू करो|अनडू))$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

@MainActor extension Agent {
    // What undoing would mean for this step. Steps that only look change nothing.
    func remember(_ step: Step, _ screen: Screen, asked: Bool) {
        let item = screen.items.first { $0.id == step.id }
        switch step.action {
        case "type": if item.map(Policy.isSearch) != true { lastDone = .edit(app: screen.app) }
        case "press":
            guard let item = item else { return }
            let words = Set(Policy.words(item.name))
            if asked, !words.isDisjoint(with: ["send", "post", "publish", "share", "submit", "call", "forward"]) { lastDone = .sent }
            else if asked, !words.isDisjoint(with: ["pay", "buy", "order", "purchase", "checkout", "rent"]) { lastDone = .paid }
            else if ["checkbox", "switch"].contains(item.kind) { lastDone = .toggle(name: item.name, app: screen.app) }
            else if asked { lastDone = .edit(app: screen.app) }
        case "key" where asked: lastDone = Policy.key(step.key) == "return" ? .sent : .edit(app: screen.app)
        case "menu": lastDone = .edit(app: screen.app)
        case "window": lastDone = .window
        case "open": lastDone = .opened(step.app ?? item?.name ?? "it")
        default: break
        }
    }

    func undo() async throws -> Ending {
        let last = lastDone
        lastDone = .nothing
        switch last {
        case .nothing: return .finished("There's nothing I can undo.")
        case .sent: return .finished("That was sent, so I can't undo it.")
        case .paid: return .finished("I can't undo a payment.")
        case .opened(let name): return .finished("I only opened \(name). There's nothing to undo.")
        case .window: return .finished(try await hands.undoWindow() ? "Done." : "I can't move it back.")
        case .toggle(let name, let app):
            _ = await hands.bring(app, in: app)
            let screen = try await look()
            guard screen.app == app, let item = screen.items.first(where: { $0.name == name && ["checkbox", "switch"].contains($0.kind) }) else { return .finished("I can't find “\(name)” any more.") }
            _ = try await hands.press(item.id)
            return .finished("Done.")
        case .edit(let app):
            _ = await hands.bring(app, in: app)
            let before = try await look()
            guard before.app == app else { return .finished("I can't get back to \(app).") }
            _ = try await hands.key("cmd+z")
            await hands.settle()
            return .finished(try await look().fingerprint != before.fingerprint ? "Done." : "\(app) didn't undo it.")
        }
    }
}
