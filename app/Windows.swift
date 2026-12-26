// Finds, raises and moves the real windows, on all your screens.
import AppKit

struct OpenWindow: @unchecked Sendable {
    let element: AXUIElement
    let pid: pid_t
    let app: String
    let title: String
    let frame: CGRect
    let minimized: Bool
}

extension MacHands {
    static func displays() -> [Display] {
        let screens = NSScreen.screens
        // Windows measure from the top of the first screen, NSScreen from its bottom.
        let height = screens.first?.frame.maxY ?? 0
        return screens.enumerated().map { index, screen in
            let area = screen.visibleFrame
            return Display(name: screen.localizedName,
                area: CGRect(x: area.minX, y: height - area.maxY, width: area.width, height: area.height), main: index == 0)
        }
    }

    // The windows on the desktops that you see now. Never those of blocked apps.
    func openWindows() async throws -> [OpenWindow] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != getpid()
                && !Policy.blocked.contains($0.bundleIdentifier ?? "")
        }.map { ($0.processIdentifier, $0.localizedName ?? "App") }
        let front = target?.processIdentifier
        return try await background {
            apps.sorted { ($0.0 == front ? 0 : 1) < ($1.0 == front ? 0 : 1) }.flatMap { pid, name -> [OpenWindow] in
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.4)
                return ((attribute(app, "AXWindows") as? [AXUIElement]) ?? []).compactMap { MacHands.window($0, pid, name) }
            }
        }
    }

    nonisolated private static func window(_ element: AXUIElement, _ pid: pid_t, _ name: String) -> OpenWindow? {
        guard clean(attribute(element, "AXSubrole")) == "AXStandardWindow",
            let frame = rectangle(attribute(element, "AXPosition"), attribute(element, "AXSize"))
        else { return nil }
        return OpenWindow(element: element, pid: pid, app: name, title: clean(attribute(element, "AXTitle")), frame: frame,
            minimized: (attribute(element, "AXMinimized") as? Bool) ?? false)
    }

    // For the model: the screens, and what's on them.
    func windows() async -> String {
        let screens = MacHands.displays()
        guard let all = try? await openWindows() else { return "" }
        return "Screens: " + Place.labels(screens).joined(separator: "; ") + "\n" + all.prefix(16).map {
            "\($0.app): “\($0.title.prefix(50))”, " + ($0.minimized ? "minimized" : "on \(screens[Place.screen(of: $0.frame, screens)].name)")
        }.joined(separator: "\n")
    }

    func arrangement() async -> (apps: [String], screens: [String]) {
        let screens = MacHands.displays()
        var apps: [String] = []
        for window in (try? await openWindows()) ?? [] where !apps.contains(window.app) { apps.append(window.app) }
        return (apps, Place.sorted(screens).map { Place.plainName($0, screens) }.filter { !$0.isEmpty })
    }

    // Brings a window to the front, and moves it if `place` says where to.
    func window(_ name: String, to place: String) async throws -> String {
        guard AXIsProcessTrusted() else { throw Problem("Turn on Accessibility for Cue in Settings first.") }
        let screens = MacHands.displays()
        guard !screens.isEmpty else { throw Problem("I can't find a screen.") }
        let chosen: OpenWindow
        if name.isEmpty {
            let app = try current(), pid = app.processIdentifier, title = app.localizedName ?? "App"
            guard let here = try await background({ MacHands.window(try frontWindow(AXUIElementCreateApplication(pid)), pid, title) })
            else { throw Problem("\(title) has no window I can move.") }
            chosen = here
        } else {
            let all = try await openWindows()
            guard let index = Place.pick(name, all.map { ($0.app, $0.title) }) else {
                throw Problem("I can't tell which window “\(name)” is. Open windows: "
                    + all.prefix(12).map { "\($0.app) “\($0.title.prefix(40))”" }.joined(separator: "; "))
            }
            chosen = all[index]
        }
        guard let app = NSRunningApplication(processIdentifier: chosen.pid) else { throw Problem("That app has closed.") }
        let front = ["", "front"].contains(place.lowercased())
        if !front { lastWindow = (chosen, chosen.frame) }
        let from = Place.screen(of: chosen.frame, screens)
        let spot = front ? nil : try Place.spot(place, screens, from: from)
        if (attribute(chosen.element, "AXFullScreen") as? Bool) == true, !front {
            throw Problem("That window is in full screen, so it can't move. Leave full screen first.")
        }
        if chosen.minimized { AXUIElementSetAttributeValue(chosen.element, "AXMinimized" as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(chosen.element, "AXMain" as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(chosen.element, "AXRaise" as CFString)
        try await bringForward(app)
        use(app)
        let title = Dialog.short(chosen.app)
        guard let spot = spot else { return "\(title) is in front." }
        let goal = Place.frame(chosen.frame, screens, from: from, spot)
        let aim = spot.screen ?? from
        let now = try await background { try MacHands.put(chosen, goal) }
        guard Place.screen(of: now, screens) == aim else {
            throw Problem("\(chosen.app) didn't let its window move there.")
        }
        // Some windows have a size of their own. Say so rather than claim it fits.
        let asked = ["left", "right", "top", "bottom", "fill"].contains(spot.part)
        let fits = abs(now.width - goal.width) < 24 && abs(now.height - goal.height) < 24
            && abs(now.minX - goal.minX) < 24 && abs(now.minY - goal.minY) < 24
        // Short, and in words people use: no titles, tabs or screen models.
        let side = Place.plainName(aim, screens), where_ = side.isEmpty ? "the screen" : "the \(side) screen"
        if asked, !fits { return "Moved \(title) to \(where_), but it can't take that exact size." }
        let other = spot.screen == nil || side.isEmpty ? "" : " of \(where_)"
        switch spot.part {
        case "fill": return "\(title) now fills \(where_)."
        case "center": return "\(title) is in the middle now."
        case "": return "Moved \(title) to \(where_)."
        default: return "Moved \(title) to the \(spot.part) half\(other)."
        }
    }

    // Back to where it was before the last move.
    func undoWindow() async throws -> Bool {
        guard let last = lastWindow else { return false }
        lastWindow = nil
        let now = try await background { try MacHands.put(last.window, last.frame) }
        return abs(now.minX - last.frame.minX) < 24 && abs(now.minY - last.frame.minY) < 24
    }

    nonisolated private static func put(_ window: OpenWindow, _ goal: CGRect) throws -> CGRect {
        let app = AXUIElementCreateApplication(window.pid)
        // With this on, some browsers slide slowly to their place, or stop halfway.
        let enhanced = (attribute(app, "AXEnhancedUserInterface") as? Bool) == true
        if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        defer { if enhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }
        func place() {
            var at = goal.origin
            if let value = AXValueCreate(.cgPoint, &at) { AXUIElementSetAttributeValue(window.element, "AXPosition" as CFString, value) }
        }
        func resize() {
            var size = goal.size
            if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window.element, "AXSize" as CFString, value) }
        }
        // macOS limits the size to the screen it's on. So go there, then size, then again.
        place()
        if abs(goal.width - window.frame.width) > 1 || abs(goal.height - window.frame.height) > 1 { resize(); place() }
        var last = window.frame
        for _ in 0..<10 {
            usleep(80_000)
            guard let now = rectangle(attribute(window.element, "AXPosition"), attribute(window.element, "AXSize")) else {
                throw Failure(code: "gone", message: "That window has closed.")
            }
            if now == last, now != window.frame { return now }
            last = now
        }
        return last
    }
}
