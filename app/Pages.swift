// Scrolling, and reading a chat, in the real apps.
import AppKit

private func node(_ element: AXUIElement) -> Node? { read(element) }

extension MacHands {
    // An open browser is the one you're using.
    func running(_ name: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.activationPolicy == .regular && $0.bundleURL?.deletingPathExtension().lastPathComponent == name }
    }

    func messengers() -> [String] {
        let known = ["net.whatsapp.WhatsApp", "com.apple.MobileSMS", "ru.keepcoder.Telegram", "com.tinyspeck.slackmacgap",
            "org.whispersystems.signal-desktop", "com.hnc.Discord", "com.microsoft.teams2"]
        let all = known.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.deletingPathExtension().lastPathComponent }
        return all.filter(running) + all.filter { !running($0) }
    }

    func scroll(down: Bool) async throws -> Bool {
        let app = try current(), pid = app.processIdentifier
        if let moved = try await background({ try MacHands.slide(pid, down) }) { return moved }
        // A web page has no scroll bar to move. It can show its next part itself, also
        // when that scrolls in a box of its own, as on LinkedIn. Keys don't reach that.
        if try await background({ MacHands.showNext(pid, down) }) { return true }
        // Else the keys, on the page itself.
        try await background { MacHands.focusPage(pid) }
        let before = try await background { MacHands.places(pid) }
        _ = try await key(down ? "pagedown" : "pageup")
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 120_000_000)
            if try await background({ MacHands.places(pid) }) != before { return true }
        }
        return false
    }

    nonisolated private static func walk(_ pid: pid_t, limit: Int = 2500, _ visit: (AXUIElement, String) -> Bool) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let window = try? frontWindow(app) else { return }
        let end = ProcessInfo.processInfo.systemUptime + 1.5
        var queue = [window], at = 0
        while at < queue.count, at < limit, ProcessInfo.processInfo.systemUptime < end {
            let element = queue[at]
            at += 1
            if visit(element, clean(attribute(element, "AXRole"))) { queue += (attribute(element, "AXChildren") as? [AXUIElement]) ?? [] }
        }
    }

    nonisolated private static func frame(_ element: AXUIElement) -> CGRect? {
        rectangle(attribute(element, "AXPosition"), attribute(element, "AXSize"))
    }

    // Moves the scroll bar of the biggest part of the window. Nil if there's none.
    nonisolated private static func slide(_ pid: pid_t, _ down: Bool) throws -> Bool? {
        var best: (bar: AXUIElement, room: CGFloat, size: CGFloat, area: AXUIElement)?
        walk(pid) { element, role in
            if role == "AXScrollArea", let box = frame(element), let bar = asElement(attribute(element, "AXVerticalScrollBar")) {
                var can = DarwinBoolean(false)
                AXUIElementIsAttributeSettable(bar, "AXValue" as CFString, &can)
                let size = box.width * box.height
                if can.boolValue, size > best?.size ?? 0 { best = (bar, box.height, size, element) }
            }
            // The page's own insides are long, and hold no more scroll bars that matter.
            return !["AXWebArea", "AXTable", "AXOutline", "AXTextArea"].contains(role)
        }
        guard let found = best, let value = (attribute(found.bar, "AXValue") as? NSNumber)?.doubleValue else { return nil }
        if down ? value >= 0.9995 : value <= 0.0005 { return false }
        let inside = ((attribute(found.area, "AXContents") as? [AXUIElement]) ?? []).compactMap { frame($0)?.height }.max() ?? 0
        let hidden = inside - found.room
        let step = hidden > 1 ? min(1, Double(found.room * 0.8 / hidden)) : 0.1
        let goal = min(1, max(0, value + (down ? step : -step)))
        AXUIElementSetAttributeValue(found.bar, "AXValue" as CFString, NSNumber(value: goal))
        usleep(60_000)
        let now = (attribute(found.bar, "AXValue") as? NSNumber)?.doubleValue ?? value
        // A bar that takes no value: try the keys instead.
        return abs(now - value) > 0.00001 ? true : nil
    }

    // Texts in the middle of the page, in reading order. What's out of view is given
    // the edge as its place. So those “below” are the ones at the lower edge.
    nonisolated private static func showNext(_ pid: pid_t, _ down: Bool) -> Bool {
        var page: AXUIElement?
        walk(pid) { element, role in
            if page == nil, role == "AXWebArea" { page = element }
            return page == nil
        }
        guard let web = page, let view = frame(web), view.height > 100 else { return false }
        let end = ProcessInfo.processInfo.systemUptime + 2.5
        var stack = [web], seen: [(AXUIElement, CGFloat)] = [], hidden: [(AXUIElement, CGFloat)] = [], count = 0
        while let element = stack.popLast(), count < 9000, ProcessInfo.processInfo.systemUptime < end {
            count += 1
            let role = clean(attribute(element, "AXRole"))
            if ["AXStaticText", "AXHeading", "AXImage"].contains(role) {
                guard let box = frame(element), box.width > 1, abs(box.midX - view.midX) < view.width * 0.25 else { continue }
                // Out of view: pressed flat against an edge, or really beyond it.
                if box.height <= 2 || box.minY >= view.maxY - 3 || box.maxY <= view.minY + 3 { hidden.append((element, box.midY)) } else { seen.append((element, box.minY)) }
                // Enough to know the next part.
                if down, seen.count > 2, hidden.suffix(30).filter({ $0.1 > view.midY }).count == 30 { break }
                continue
            }
            stack += ((attribute(element, "AXChildren") as? [AXUIElement]) ?? []).reversed()
        }
        let far = seen.count / 3, marks = seen.count > 4 ? [seen[0], seen[seen.count / 2], seen[seen.count - 1]] : seen
        let list = down ? hidden.filter { $0.1 > view.midY }.map(\.0) : hidden.filter { $0.1 <= view.midY }.map(\.0).reversed()
        guard !list.isEmpty, !marks.isEmpty else { return false }
        // Some things don't move, such as a bar at the top. So a few are tried.
        for index in [min(far, list.count - 1), 0] {
            AXUIElementPerformAction(list[index], "AXScrollToVisible" as CFString)
            for _ in 0..<5 {
                usleep(90_000)
                if marks.contains(where: { abs((frame($0.0)?.minY ?? -9999) - $0.1) > 3 }) { return true }
            }
        }
        return false
    }

    // Back to what we were talking about: the app, and the page's tab.
    func bring(_ name: String, in app: String) async -> Bool {
        guard let found = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && !$0.isTerminated
            && ($0.localizedName == app || $0.bundleURL?.deletingPathExtension().lastPathComponent == app) }),
            !Policy.blocked.contains(found.bundleIdentifier ?? "")
        else { return false }
        use(found)
        try? await bringForward(found)
        let pid = found.processIdentifier, wanted = name.lowercased()
        guard Hints.browsers.contains(found.bundleIdentifier ?? "") else { return true }
        _ = try? await background {
            func has(_ element: AXUIElement) -> Bool {
                [clean(attribute(element, "AXTitle")), clean(attribute(element, "AXDescription"))].contains { $0.lowercased().contains(wanted) }
            }
            guard let window = try? frontWindow(AXUIElementCreateApplication(pid)), !has(window) else { return }
            var tab: AXUIElement?
            MacHands.walk(pid) { element, role in
                if tab == nil, ["AXRadioButton", "AXTab"].contains(role), has(element) { tab = element }
                return tab == nil && role != "AXWebArea"
            }
            if let tab = tab { AXUIElementPerformAction(tab, kAXPressAction as CFString); usleep(300_000) }
        }
        return true
    }

    nonisolated private static func focusPage(_ pid: pid_t) {
        walk(pid) { element, role in
            guard role == "AXWebArea" else { return true }
            if let focus = asElement(attribute(AXUIElementCreateApplication(pid), "AXFocusedUIElement")),
                !["AXTextField", "AXComboBox", "AXTextArea"].contains(clean(attribute(focus, "AXRole"))) { return false }
            AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
            return false
        }
    }

    // Where things are. If that stays the same, the page didn't move.
    nonisolated private static func places(_ pid: pid_t) -> String {
        var found: [String] = [], page = false
        walk(pid, limit: 900) { element, role in
            if role == "AXWebArea" { page = true }
            if role == "AXStaticText" || role == "AXLink" || role == "AXHeading" || role == "AXRow" || role == "AXImage", found.count < 120, let box = frame(element) {
                found.append("\(Int(box.minY))")
            }
            return true
        }
        return (page ? "page " : "") + found.joined(separator: ",")
    }

    // What's written in the open chat: all that stands above the field you type in.
    // The list of other chats beside it is left out, so nobody's words get mixed up.
    func lines(in app: String) async -> [String] {
        guard let pid = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && ($0.localizedName == app || $0.bundleURL?.deletingPathExtension().lastPathComponent == app)
        })?.processIdentifier else { return [] }
        return (try? await background { () -> [String] in
            var field: CGRect?
            var texts: [(String, CGRect)] = []
            MacHands.walk(pid, limit: 4000) { element, role in
                guard let node = node(element), !node.isSecure, let box = node.frame else { return true }
                if textKinds.contains(role) {
                    let words = Policy.words(node.name)
                    if !words.contains("search"), box.midY > field?.midY ?? -10_000 { field = box }
                    return false
                }
                let text = clean(node.value as? String ?? "").isEmpty ? node.name : clean(node.value as? String ?? "")
                if role == "AXStaticText" || node.children.isEmpty || text.lowercased().contains("received from"), !text.isEmpty, role != "AXButton" || text.contains(",") {
                    texts.append((text, box))
                }
                return role != "AXStaticText"
            }
            guard let field = field else { return [] }
            return texts.filter { $0.1.midY < field.minY && $0.1.midX > field.minX - 80 && $0.1.midX < field.maxX + 120 }.map(\.0)
        }) ?? []
    }
}
