// Reads and presses controls through macOS Accessibility. Both the app and the
// step 1 helper use it. Password fields are always skipped.
import AppKit
import ApplicationServices
import Foundation

struct Failure: Error {
    let code: String
    let message: String
}

struct Control: @unchecked Sendable {
    let element: AXUIElement
    let role: String
    let name: String
    let frame: CGRect
    let enabled: Bool
    let path: [String]  // named containers around it, outermost first
    var value = ""  // what a field holds, or what a popup shows
    var states: [String] = []  // on, off, selected, cursor here
    var isSearch = false

    // What makes a control "the same one" after the screen was redrawn.
    var signature: String { ([role, name] + path).joined(separator: "\u{1}") }
}

let kinds: [String: String] = [
    "AXButton": "button", "AXLink": "link", "AXCheckBox": "checkbox",
    "AXRadioButton": "radio", "AXPopUpButton": "popup", "AXMenuButton": "menu button",
    "AXTextField": "text field", "AXTextArea": "text area", "AXComboBox": "combo box",
    "AXSlider": "slider", "AXSwitch": "switch", "AXDisclosureTriangle": "disclosure",
    "AXMenuItem": "menu item", "AXTab": "tab", "AXRow": "row", "AXCell": "row",
]
let textKinds: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
let maxNodes = 4000
let maxDepth = 60
let maxSeconds = 2.0

// MARK: - Reading the accessibility tree

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
    }
    return value
}

func asElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func clean(_ value: Any?, _ limit: Int = 80) -> String {
    guard let text = value as? String else { return "" }
    // Never split a whole document just to keep its first words.
    let words = text.prefix(limit * 4).split(whereSeparator: { $0.isWhitespace || $0.isNewline })
    return String(words.joined(separator: " ").prefix(limit))
}

// The start and the end, so a check after typing sees both.
func excerpt(_ text: String) -> String {
    if text.count <= 160 { return clean(text, 160) }
    return clean(String(text.prefix(90)), 90) + " … " + clean(String(text.suffix(60)), 60)
        + " (\(text.count) characters)"
}

func rectangle(_ position: CFTypeRef?, _ size: CFTypeRef?) -> CGRect? {
    guard let position = position, let size = size,
        CFGetTypeID(position) == AXValueGetTypeID(),
        CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var extent = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
    else { return nil }
    return CGRect(origin: origin, size: extent)
}

struct Node {
    let role: String
    let subrole: String
    let name: String
    let frame: CGRect?
    let enabled: Bool
    let children: [AXUIElement]
    let value: AnyObject?
    let selected: Bool
    let identifier: String

    var isSecure: Bool { subrole == "AXSecureTextField" }
}

// One round trip for all attributes. Asking one by one is several times slower.
let wanted = [
    "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue",
    "AXHelp", "AXPosition", "AXSize", "AXEnabled", "AXChildren", "AXValue", "AXSelected",
    "AXIdentifier",
]

func read(_ element: AXUIElement) -> Node? {
    var result: CFArray?
    let status = AXUIElementCopyMultipleAttributeValues(
        element, wanted as CFArray, AXCopyMultipleAttributeOptions(), &result)
    guard status == .success, let values = result as? [AnyObject], values.count == wanted.count
    else { return nil }
    let role = clean(values[0])
    guard !role.isEmpty else { return nil }
    let subrole = clean(values[1])
    let name = [2, 3, 4, 5].map { clean(values[$0]) }.first { !$0.isEmpty } ?? ""
    return Node(
        role: role,
        subrole: subrole,
        name: name,
        frame: rectangle(values[6], values[7]),
        enabled: (values[8] as? Bool) ?? true,
        children: (values[9] as? [AXUIElement]) ?? [],
        value: subrole == "AXSecureTextField" ? nil : values[10],
        selected: (values[11] as? Bool) ?? false,
        identifier: clean(values[12]))
}

// Many links and buttons have no title, only a text label inside them.
func innerText(_ element: AXUIElement, depth: Int = 0) -> String {
    guard depth < 5, let node = read(element), !node.isSecure else { return "" }
    var parts: [String] = []
    for child in node.children.prefix(12) {
        guard let inner = read(child), !inner.isSecure else { continue }
        if inner.role == "AXStaticText" || inner.role == "AXTextField" {
            let text = clean(inner.value)
            parts.append(text.isEmpty ? inner.name : text)
        } else if inner.role == "AXImage" || inner.role == "AXHeading" {
            parts.append(inner.name.isEmpty ? innerText(child, depth: depth + 1) : inner.name)
        } else if !textKinds.contains(inner.role) {
            parts.append(innerText(child, depth: depth + 1))
        }
    }
    return clean(parts.filter { !$0.isEmpty }.joined(separator: " "), 120)
}

let windowButtons = [
    "AXCloseButton": "close window", "AXMinimizeButton": "minimize window",
    "AXZoomButton": "zoom window", "AXFullScreenButton": "full screen",
]

func fullName(_ element: AXUIElement, _ node: Node) -> String {
    if !node.name.isEmpty { return node.name }
    if let known = windowButtons[node.subrole] { return known }
    if let label = asElement(attribute(element, "AXTitleUIElement")) {
        let value = clean(attribute(label, "AXValue"))
        let text = value.isEmpty ? clean(attribute(label, "AXTitle")) : value
        if !text.isEmpty { return text }
    }
    if textKinds.contains(node.role) { return "" }
    return innerText(element)
}

func frontWindow(_ app: AXUIElement) throws -> AXUIElement {
    // A small popup, such as a password manager's, takes the focus but isn't what you look at.
    if let focused = asElement(attribute(app, "AXFocusedWindow")), let main = asElement(attribute(app, "AXMainWindow")),
        !["AXStandardWindow", "AXDialog", "AXSystemDialog", "AXFloatingWindow"].contains(attribute(focused, "AXSubrole") as? String ?? ""),
        attribute(focused, "AXRole") as? String == "AXWindow", clean(attribute(focused, "AXTitle")).isEmpty,
        attribute(main, "AXSubrole") as? String == "AXStandardWindow", !clean(attribute(main, "AXTitle")).isEmpty { return main }
    for name in ["AXFocusedWindow", "AXMainWindow"] {
        if let window = asElement(attribute(app, name)) { return window }
    }
    if let windows = attribute(app, "AXWindows") as? [AXUIElement], let first = windows.first {
        return first
    }
    throw Failure(code: "no_window", message: "That app has no open window I can read.")
}

// A window on another desktop. Some apps share its content only once it's in view.
func isElsewhere(_ pid: pid_t) -> Bool {
    let app = AXUIElementCreateApplication(pid)
    return (attribute(app, "AXWindows") as? [AXUIElement])?.isEmpty ?? false
        && asElement(attribute(app, "AXMainWindow")) != nil
}

struct Scan: @unchecked Sendable {
    var controls: [Control] = []
    var title = ""
    var partial = false
    var more = false  // Something is scrolled out of view.
    var loading = false
    var hasPage = false
    var text = ""  // Labels and paragraphs that aren't part of a control.

    var fingerprint: String {
        controls.map { $0.signature + $0.value + $0.states.joined() }.joined(separator: "\n")
            + title + text
    }
}

// Chromium browsers share the page only with something that asks like this.
func isChromium(_ pid: pid_t) -> Bool {
    kindLock.lock()
    defer { kindLock.unlock() }
    if let known = chromium[pid] { return known }
    guard let app = NSRunningApplication(processIdentifier: pid)?.bundleURL else { return false }
    // They bring a framework with their own name. Apps that only show a page inside
    // use one of the two shared ones.
    let parts = (try? FileManager.default.contentsOfDirectory(atPath: app.appendingPathComponent("Contents/Frameworks").path)) ?? []
    let own = parts.filter { $0.hasSuffix(" Framework.framework") && !$0.hasPrefix("Electron") && !$0.hasPrefix("Chromium Embedded") }
    let found = own.contains { FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Frameworks/\($0)/Resources/chrome_100_percent.pak").path) }
    chromium[pid] = found
    return found
}
private let kindLock = NSLock()
private var chromium: [pid_t: Bool] = [:]

// Once per app is enough. Asking again on every look costs time.
private let wakeLock = NSLock()
private var awake: Set<pid_t> = []
func wake(_ pid: pid_t, _ app: AXUIElement) {
    wakeLock.lock()
    defer { wakeLock.unlock() }
    guard awake.insert(pid).inserted else { return }
    if isChromium(pid) {
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
    // Electron apps build their accessibility tree only when somebody asks.
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
}

func scan(_ pid: pid_t, textLimit: Int = 1000) throws -> Scan {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)
    wake(pid, app)

    let window = try frontWindow(app)
    let windowFrame = rectangle(attribute(window, "AXPosition"), attribute(window, "AXSize"))
    let cursor = asElement(attribute(app, "AXFocusedUIElement"))
    let deadline = ProcessInfo.processInfo.systemUptime + maxSeconds
    var result = Scan(title: clean(attribute(window, "AXTitle")))
    var visited = 0
    var texts: [String] = []
    var size = 0

    func add(_ text: String) {
        if text.isEmpty || size >= textLimit || texts.last == text { return }
        texts.append(text)
        size += text.count + 1
    }

    // Returns the text inside, so a row or button can use it as its name.
    // `clip` is what can be seen here. `inside` is true in a row or button.
    func walk(_ element: AXUIElement, _ depth: Int, _ path: [String], _ clip: CGRect?,
        _ inside: Bool) -> [String]
    {
        if visited >= maxNodes || depth > maxDepth
            || ProcessInfo.processInfo.systemUptime > deadline
        {
            result.partial = true
            return []
        }
        visited += 1
        guard let node = read(element), !node.isSecure else { return [] }

        // Only things that scroll are cut off. A full-screen window has its
        // toolbar outside its own frame.
        if let clip = clip, let frame = node.frame, frame.width > 0, frame.height > 0,
            !clip.intersects(frame)
        {
            result.more = true
            return []
        }
        var visible = clip
        if node.role == "AXScrollArea" || node.role == "AXWebArea", let frame = node.frame,
            frame.width > 0, frame.height > 0
        {
            let base = clip ?? (node.role == "AXWebArea" ? windowFrame ?? frame : frame)
            visible = node.role == "AXWebArea" ? base : base.intersection(frame)
        }
        if node.role == "AXWebArea" { result.hasPage = true }
        if node.role == "AXWebArea", let done = attribute(element, "AXLoadingProgress") as? Double,
            done < 1
        {
            result.loading = true
        }

        if node.role == "AXStaticText" {
            let text = clean(node.value, 400)
            let shown = text.isEmpty ? node.name : text
            if !inside { add(shown) }
            return shown.isEmpty ? [] : [shown]
        }
        // In a list, a field usually just shows a name, such as a file's.
        if inside, node.role == "AXTextField", !(cursor.map { CFEqual($0, element) } ?? false) {
            let text = clean(node.value)
            return text.isEmpty ? [] : [text]
        }

        // A table can have thousands of rows. Ask only for the visible ones.
        var children = node.children
        if node.role == "AXTable" || node.role == "AXOutline",
            let rows = attribute(element, "AXVisibleRows") as? [AXUIElement], !rows.isEmpty
        {
            if rows.count < ((attribute(element, "AXRows") as? [AXUIElement])?.count ?? 0) {
                result.more = true
            }
            children = rows
        }

        let isRow = node.role == "AXRow" || (node.role == "AXCell" && !inside)
        let isControl = isRow || (kinds[node.role] != nil && node.role != "AXCell")
        let place = result.controls.count
        let named = depth > 0 && !isControl && !node.name.isEmpty
            && node.role != "AXCell" && node.role != "AXImage"
        let next = named ? path + ["\(node.role):\(node.name)"] : path
        var words: [String] = []
        for child in children {
            words += walk(child, depth + 1, next, visible, inside || (isControl && node.role != "AXTextArea"))
        }
        if node.role == "AXImage", !node.name.isEmpty, words.isEmpty { words = [node.name] }
        guard isControl, let frame = node.frame, frame.width >= 4, frame.height >= 4 else {
            return words
        }

        let inner = clean(words.joined(separator: " "), 120)
        var name = node.name
        if name.isEmpty { name = windowButtons[node.subrole] ?? "" }
        if name.isEmpty, !textKinds.contains(node.role) { name = inner }
        if name.isEmpty, !isRow { name = fullName(element, node) }
        if isRow && name.isEmpty { return words }

        var control = Control(
            element: element, role: node.role, name: name, frame: frame, enabled: node.enabled,
            path: path)
        switch node.role {
        case "AXTextField", "AXTextArea", "AXComboBox":
            control.value = excerpt((node.value as? String) ?? "")
            control.isSearch = node.subrole == "AXSearchField"
        case "AXPopUpButton", "AXMenuButton": control.value = clean(node.value)
        case "AXSlider": if let number = node.value as? NSNumber { control.value = "\(number)" }
        case "AXCheckBox", "AXSwitch":
            if let number = node.value as? NSNumber {
                control.states.append(number == 0 ? "off" : "on")
            }
        case "AXRadioButton", "AXTab":
            if (node.value as? NSNumber)?.intValue == 1 { control.states.append("selected") }
        default: break
        }
        if node.selected && !control.states.contains("selected") { control.states.append("selected") }
        if let cursor = cursor, CFEqual(cursor, element) { control.states.append("cursor here") }
        if name.isEmpty, !node.identifier.isEmpty {
            // Not a label, but it often tells what the control is for.
            control.states.append("internal name \(node.identifier)")
        }
        // Before anything that's inside it, as on the screen.
        result.controls.insert(control, at: place)
        return words
    }
    _ = walk(window, 0, [], nil, false)
    // The field you're typing in always counts, even if the app hides it in its tree.
    if let cursor = cursor, !result.controls.contains(where: { CFEqual($0.element, cursor) }),
        let node = read(cursor), textKinds.contains(node.role), !node.isSecure
    {
        result.controls.insert(Control(
            element: cursor, role: node.role, name: fullName(cursor, node), frame: node.frame ?? .zero,
            enabled: true, path: [], value: excerpt((node.value as? String) ?? ""),
            states: ["cursor here"], isSearch: node.subrole == "AXSearchField"), at: 0)
    }
    result.text = String(texts.joined(separator: "\n").prefix(textLimit))
    return result
}

// MARK: - Acting

// The stored control if it is still the same one. If the app redrew it, look for
// exactly one control with the same role, name and surroundings. Never guess.
func current(_ control: Control, _ pid: pid_t) throws -> (control: Control, refound: Bool) {
    // Lists reuse their rows for other content, so rows always get a new look.
    if !isRow(control), let node = read(control.element), node.role == control.role,
        !node.isSecure, let frame = node.frame, fullName(control.element, node) == control.name
    {
        return (
            Control(
                element: control.element, role: control.role, name: control.name,
                frame: frame, enabled: node.enabled, path: control.path, value: control.value,
                states: control.states, isSearch: control.isSearch), false
        )
    }
    guard !control.name.isEmpty else {
        throw Failure(code: "changed", message: "That control is gone, and it had no name to find it by.")
    }
    let fresh = try scan(pid)
    let matches = fresh.controls.filter { $0.signature == control.signature }
    let same = matches.filter { CFEqual($0.element, control.element) }
    if same.count == 1 { return (same[0], false) }
    if matches.count == 1, !fresh.partial { return (matches[0], true) }
    throw Failure(
        code: matches.count > 1 ? "ambiguous" : "changed",
        message: matches.count > 1
            ? "The screen changed and \(matches.count) controls now match. List again."
            : "The screen changed and I can't find that control. List again.")
}

func isRow(_ control: Control) -> Bool { ["AXRow", "AXCell"].contains(control.role) }

func isInside(_ element: AXUIElement, _ target: AXUIElement) -> Bool {
    var next: AXUIElement? = element
    for _ in 0..<12 {
        guard let here = next else { return false }
        if CFEqual(here, target) { return true }
        next = asElement(attribute(here, "AXParent"))
    }
    return false
}

// Only for controls that can't be pressed through accessibility.
func mouseClick(_ control: Control, _ pid: pid_t, clicks: Int = 1) throws {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
    usleep(250_000)
    guard (attribute(app, "AXFrontmost") as? Bool) == true else {
        throw Failure(code: "not_front", message: "I couldn't bring that app to the front.")
    }
    if [CGMouseButton.left, .right, .center].contains(where: {
        CGEventSource.buttonState(.hidSystemState, button: $0)
    }) {
        throw Failure(code: "user_active", message: "You're using the mouse, so I didn't click.")
    }
    guard let frame = rectangle(
        attribute(control.element, "AXPosition"), attribute(control.element, "AXSize"))
    else { throw Failure(code: "changed", message: "That control is gone. List again.") }
    let point = CGPoint(x: frame.midX, y: frame.midY)

    // Make sure nothing covers it.
    var hit: AXUIElement?
    let status = AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
    guard status == .success, let found = hit, isInside(found, control.element) else {
        throw Failure(code: "covered", message: "Something else is on top of that control.")
    }
    let home = CGEvent(source: nil)?.location
    var events: [(CGEventType, Int)] = [(.mouseMoved, 0)]
    for click in 1...clicks { events += [(.leftMouseDown, click), (.leftMouseUp, click)] }
    for (type, click) in events {
        guard let event = CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
            mouseButton: .left)
        else { throw Failure(code: "failed", message: "macOS didn't create the click.") }
        if click > 0 { event.setIntegerValueField(.mouseEventClickState, value: Int64(click)) }
        event.post(tap: .cghidEventTap)
        usleep(20_000)
    }
    if let home = home {
        CGEvent(
            mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: home,
            mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}

struct Pressed: Sendable {
    let name: String
    let method: String
    let refound: Bool
    let confirmed: Bool
}

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return names as? [String] ?? []
}

// Opens a row, such as a file: with its own action, or with a double click.
func openItem(_ stored: Control, _ pid: pid_t) throws -> Pressed {
    let (control, refound) = try current(stored, pid)
    func done(_ method: String, _ confirmed: Bool) -> Pressed {
        Pressed(name: control.name, method: method, refound: refound, confirmed: confirmed)
    }
    for element in [control.element] + (read(control.element)?.children.prefix(3) ?? [])
    where actions(element).contains("AXOpen") {
        let status = AXUIElementPerformAction(element, "AXOpen" as CFString)
        if status == .success { return done("open", true) }
        if status == .cannotComplete { return done("open", false) }
    }
    try mouseClick(control, pid, clicks: 2)
    return done("double click", true)
}

func press(_ stored: Control, _ pid: pid_t) throws -> Pressed {
    let (control, refound) = try current(stored, pid)
    guard control.enabled else {
        throw Failure(code: "disabled", message: "That control is greyed out right now.")
    }
    func done(_ method: String, confirmed: Bool = true) -> Pressed {
        Pressed(name: control.name, method: method, refound: refound, confirmed: confirmed)
    }

    if textKinds.contains(control.role),
        AXUIElementSetAttributeValue(
            control.element, "AXFocused" as CFString, kCFBooleanTrue) == .success
    {
        return done("focus")
    }
    // A row gets selected. Opening it is a separate step.
    if isRow(control) {
        // A row in a sidebar is a way to go somewhere. It only reacts to a click.
        if control.path.contains(where: { $0.lowercased().contains("sidebar") }) {
            try mouseClick(control, pid)
            return done("mouse")
        }
        if AXUIElementSetAttributeValue(
            control.element, "AXSelected" as CFString, kCFBooleanTrue) == .success
        {
            return done("select")
        }
    }
    if actions(control.element).contains("AXPress") {
        let status = AXUIElementPerformAction(control.element, "AXPress" as CFString)
        if status == .success { return done("press") }
        // The app may have acted and then been too busy to say so, for example
        // because a dialog opened. Pressing again could do it twice.
        if status == .cannotComplete {
            return done("press", confirmed: false)
        }
        if status != .actionUnsupported {
            throw Failure(code: "failed", message: "The app refused the press (\(status.rawValue)).")
        }
    }
    try mouseClick(control, pid)
    return done("mouse")
}

// MARK: - The menu bar

enum MenuFind {
    case list([String])
    case item(AXUIElement, String)
}

func menuTitles(_ pid: pid_t) -> [String] {
    menuItems(AXUIElementCreateApplication(pid)).map(\.0)
}

// Not the Apple menu: it can shut the Mac down.
private func menuItems(_ app: AXUIElement) -> [(String, AXUIElement)] {
    guard let bar = asElement(attribute(app, "AXMenuBar")) else { return [] }
    return (read(bar)?.children ?? []).dropFirst().compactMap { item in
        let title = clean(attribute(item, "AXTitle"))
        return title.isEmpty ? nil : (title, item)
    }
}

// Finds “File > Export” without opening any menu.
func findMenu(_ path: String, _ pid: pid_t) throws -> MenuFind {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)
    func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces)
    }
    var level = menuItems(app)
    let parts = path.split(separator: ">").map { plain(String($0)) }.filter { !$0.isEmpty }
    guard !parts.isEmpty else { return .list(level.map(\.0)) }
    for (index, part) in parts.enumerated() {
        guard let (title, element) = level.first(where: { plain($0.0) == part }) else {
            throw Failure(
                code: "no_menu",
                message: "There's no menu item “\(part)”. There is: "
                    + level.map(\.0).prefix(40).joined(separator: ", "))
        }
        guard let node = read(element) else {
            throw Failure(code: "changed", message: "The menu changed.")
        }
        guard let menu = node.children.first else {
            guard index == parts.count - 1 else {
                throw Failure(code: "no_menu", message: "“\(title)” has no submenu.")
            }
            guard node.enabled else {
                throw Failure(code: "disabled", message: "The menu item “\(title)” is greyed out.")
            }
            return .item(element, title)
        }
        level = (read(menu)?.children ?? []).compactMap { item in
            guard let entry = read(item), !entry.name.isEmpty else { return nil }
            return (entry.name + (entry.enabled ? "" : " (greyed out)"), item)
        }
        if index < parts.count - 1 {
            level = level.map { ($0.0.replacingOccurrences(of: " (greyed out)", with: ""), $0.1) }
        }
    }
    return .list(level.map(\.0))
}
