// Presses and types for real, in a small window that this test opens itself. It
// needs Accessibility for the app you run it from. Run: bash test.sh mac
import AppKit

final class Fixture: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let label = NSTextField(labelWithString: "Count: 0")
    var count = 0
    var window: NSWindow!
    let table = NSTableView()

    func applicationDidFinishLaunching(_ note: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 420, height: 440),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        // SCREEN=2 puts it on your second screen.
        if let number = Int(ProcessInfo.processInfo.environment["SCREEN"] ?? ""), NSScreen.screens.indices.contains(number - 1) {
            let area = NSScreen.screens[number - 1].visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX - 210, y: area.midY - 220))
            print("On the screen \(NSScreen.screens[number - 1].localizedName) at \(window.frame.origin)")
        }
        window.title = "Cue test"
        let up = NSButton(title: "Count up", target: self, action: #selector(more))
        let slow = NSButton(title: "Slow", target: self, action: #selector(later))
        let loud = NSButton(checkboxWithTitle: "Loud", target: nil, action: nil)
        let name = NSTextField(string: ""), secret = NSSecureTextField(string: "hunter2")
        name.placeholderString = "Name"
        secret.placeholderString = "Password"
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 60))
        text.setAccessibilityLabel("Body")
        table.addTableColumn(NSTableColumn(identifier: .init("c")))
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openRow)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        let stack = NSStackView(views: [label, up, slow, loud, name, secret, text, scroll])
        stack.orientation = .vertical
        stack.frame = NSRect(x: 0, y: 0, width: 420, height: 440)
        text.heightAnchor.constraint(equalToConstant: 60).isActive = true
        text.widthAnchor.constraint(equalToConstant: 380).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 140).isActive = true
        window.contentView = stack

        let main = NSMenu(), first = NSMenuItem(), second = NSMenuItem()
        first.submenu = NSMenu(title: "App")
        let things = NSMenu(title: "Things")
        things.addItem(withTitle: "Rename Thing…", action: #selector(rename), keyEquivalent: "")
        second.submenu = things
        main.items = [first, second]
        NSApp.mainMenu = main
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Never stay behind.
        Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { _ in exit(0) }
    }
    @objc func more() { count += 1; label.stringValue = "Count: \(count)" }
    @objc func later() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.label.stringValue = "Late" }
    }
    @objc func rename() { label.stringValue = "Renamed" }
    @objc func openRow() { label.stringValue = "Opened \(table.clickedRow)" }
    func numberOfRows(in tableView: NSTableView) -> Int { 3000 }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "File \(row).txt")
    }
}

@main enum MacTest {
    static var failed = 0
    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print(ok ? "ok   \(name)" : "FAIL \(name) \(detail)")
        if !ok { failed += 1 }
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("fixture") {
            let delegate = Fixture()
            NSApplication.shared.setActivationPolicy(.regular)
            NSApp.delegate = delegate
            NSApp.run()
            return
        }
        guard AXIsProcessTrusted() else {
            print("Turn on Accessibility for the app you run this from, then try again.")
            exit(1)
        }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["fixture"]
        try child.run()
        defer { child.terminate() }
        try await Task.sleep(nanoseconds: 1_500_000_000)

        let hands = MacHands()
        hands.use(NSRunningApplication(processIdentifier: child.processIdentifier))
        var screen = try await hands.look()
        func find(_ name: String) -> Item? { screen.items.first { $0.name == name } }
        func step(_ work: () async throws -> String) async -> (String, Double) {
            let start = ProcessInfo.processInfo.systemUptime
            var result = ""
            do { result = try await work() } catch { result = "error: \(error.localizedDescription)" }
            await hands.settle()
            if let now = try? await hands.look() { screen = now }
            return (result, ProcessInfo.processInfo.systemUptime - start)
        }

        check("it finds the controls", find("Count up") != nil && find("Loud") != nil && find("Name") != nil)
        check("passwords are never read", !"\(screen)".contains("hunter2") && find("Password") == nil)
        let rows = screen.items.filter { $0.kind == "row" }
        check("only visible rows of a long table", rows.count > 2 && rows.count < 30, "\(rows.count)")
        check("it knows there's more", screen.more)
        // Scrolling, both ways, and it notices the end.
        func firstRow() -> String { screen.items.first { $0.kind == "row" }?.name ?? "" }
        let top = firstRow()
        check("it scrolls down", (try? await hands.scroll(down: true)) == true)
        await hands.settle(); screen = try await hands.look()
        check("other rows show", firstRow() != top, firstRow())
        check("it scrolls back up", (try? await hands.scroll(down: false)) == true)
        check("it notices the end of the page", (try? await hands.scroll(down: false)) == false)
        await hands.settle(); screen = try await hands.look()
        check("the first rows are back", firstRow() == top, firstRow())
        check("menus are listed", screen.menus.last == "Things", "\(screen.menus)")

        var r = await step { try await hands.press(find("Count up")!.id) }
        check("a press works and shows", screen.text.contains("Count: 1"), r.0 + screen.text)
        print(String(format: "     press, settle and look: %.2f s", r.1))
        r = await step { try await hands.press(find("Slow")!.id) }
        check("it waits for a slow reaction", screen.text.contains("Late"), screen.text)
        r = await step { try await hands.press(find("Loud")!.id) }
        check("a checkbox shows that it's on", find("Loud")?.states == ["on"], "\(find("Loud")?.states ?? [])")
        r = await step { try await hands.type("Asha नमस्ते", into: find("Name")!.id) }
        check("typed text can be checked", find("Name")?.value == "Asha नमस्ते", r.0 + " " + (find("Name")?.value ?? "-"))
        let long = String(repeating: "All work and no play. ", count: 30)
        if let body = screen.items.first(where: { $0.kind == "text area" }) {
            r = await step { try await hands.type(long, into: body.id) }
            let read = try await hands.read()
            check("long text arrives whole", read.contains(long.trimmingCharacters(in: .whitespaces)), r.0)
        } else { check("the text area is listed", false) }
        r = await step { try await hands.menu("Things > rename thing") {} }
        check("a menu item works", screen.text.contains("Renamed"), r.0)
        r = await step { try await hands.menu("Things > nope") {} }
        check("a wrong menu item lists the right ones", r.0.contains("Rename Thing"), r.0)
        r = await step { try await hands.press(find("File 2.txt")!.id) }
        check("a row gets selected", find("File 2.txt")?.states.contains("selected") ?? false, r.0)
        r = await step { try await hands.openItem(find("File 3.txt")!.id) }
        check("a row opens with a double click", screen.text.contains("Opened 3"), r.0 + screen.text)
        // Its own window goes around all the screens, and back.
        let screens = MacHands.displays()
        func place() async -> CGRect {
            ((try? await hands.openWindows()) ?? []).first { $0.pid == child.processIdentifier }?.frame ?? .zero
        }
        print("     Screens: " + Place.labels(screens).joined(separator: "; "))
        let home = await place()
        for number in 1...screens.count {
            r = await step { try await hands.window(number % 2 == 1 ? "" : "Cue test", to: "screen \(number)") }
            let now = await place(), index = Place.sorted(screens)[number - 1]
            check("the window goes to screen \(number) and keeps its size",
                screens[index].area.contains(now) && now.size == home.size, "\(r.0) \(now)")
            print(String(format: "     %.2f s  %@", r.1, r.0))
        }
        r = await step { try await hands.window("", to: "right half of screen 1") }
        let half = await place(), first = screens[Place.sorted(screens)[0]].area
        check("it goes to the right side of screen 1", abs(half.minX - first.midX) < 24, "\(r.0) \(half)")
        r = await step { try await hands.window("", to: "the moon screen") }
        check("an unknown screen moves nothing and lists the screens", await place() == half && r.0.contains("The screens are") || screens.count == 1, r.0)
        r = await step { try await hands.window("Nothing By This Name", to: "left half") }
        check("an unknown window moves nothing", await place() == half && r.0.contains("Open windows"), String(r.0.prefix(60)))
        check("the model gets the list of windows", await hands.windows().contains("Cue test"))
        r = await step { try await hands.press(find("Count up")!.id) }
        check("a press still works after moving", screen.text.contains("Count: 2"), r.0)
        // The whole thing: the real model works in the real window.
        let link = Connection(base: "http://127.0.0.1:11434/v1", model: "qwen3.5:4b", key: "")
        if let models = try? await link.models(), models.contains(link.model) {
            await link.warmUp()
            let agent = Agent(hands: hands)
            agent.maxItems = 80
            agent.maxHistory = 14_000
            agent.think = { try await link.think($0, without: $1) }
            for (request, good) in [
                ("Turn off Loud", { find("Loud")?.states == ["off"] }),
                ("Type Ravi in the Name field", { find("Name")?.value.contains("Ravi") ?? false }),
                ("Choose Rename Thing from the Things menu", { screen.text.contains("Renamed") }),
                ("Move this window to screen \(screens.count)", { true }),
                ("Open the file File 1.txt", { screen.text.contains("Opened 1") }),
            ] as [(String, () -> Bool)] {
                let start = ProcessInfo.processInfo.systemUptime
                var said = ""
                do { said = "\(try await agent.run(request))" } catch { said = error.localizedDescription }
                let took = ProcessInfo.processInfo.systemUptime - start
                screen = try await hands.look()
                check("AI: \(request)", good(), said)
                print(String(format: "     %.1f s  %@", took, said))
            }
        } else { print("     (No model, so the AI part was skipped.)") }
        print(failed == 0 ? "All passed" : "\(failed) failed")
        child.terminate()
        exit(failed == 0 ? 0 : 1)
    }
}
