// Works out which window is meant and where it goes. It touches nothing, so it can
// be tested without moving a window.
import CoreGraphics
import Foundation

struct Display: Equatable, Sendable {
    var name: String
    var area: CGRect  // Without the menu bar and the Dock. y grows downwards.
    var main = false
}

struct Spot: Equatable, Sendable {
    var screen: Int?  // nil: the screen it's on.
    var part = ""  // left, right, top, bottom, fill, center, or as it is.
}

enum Place {
    // “the left screen”, “screen 2”, “the Dell”, “right half of my laptop screen”.
    // Throws if it isn't clear, rather than picking one.
    static func spot(_ text: String, _ screens: [Display], from: Int) throws -> Spot {
        var words = Policy.words(text)
        var part = ""
        if let half = words.firstIndex(where: { ["half", "side"].contains($0) }), half > 0,
            ["left", "right", "top", "bottom"].contains(words[half - 1])
        {
            part = words[half - 1]
            words.removeSubrange((half - 1)...half)
        } else if let full = words.firstIndex(where: { ["fill", "full", "whole", "entire", "maximize", "maximise"].contains($0) }) {
            part = "fill"
            words.remove(at: full)
        } else if screens.count < 3, words == ["center"] || words == ["centre"] || words == ["middle"] {
            return Spot(screen: nil, part: "center")
        }
        let filler: Set<String> = ["the", "a", "my", "of", "on", "to", "in", "at", "screen", "screens", "monitor", "display", "this", "that", "one", "it", "s"]
        let rest = words.filter { !filler.contains($0) }
        // With one screen, “to the left” can only be the left half.
        if screens.count == 1, part.isEmpty, Set(words).isDisjoint(with: ["screen", "monitor", "display"]), rest.count == 1, ["left", "right"].contains(rest[0]) { return Spot(screen: nil, part: rest[0]) }
        if rest.isEmpty {
            if part.isEmpty { throw unclear(text, screens) }
            return Spot(screen: nil, part: part)
        }
        guard let screen = find(rest, screens, from) else { throw unclear(text, screens) }
        return Spot(screen: screen, part: part)
    }

    private static func unclear(_ text: String, _ screens: [Display]) -> Problem {
        let names = labels(screens).joined(separator: "; ")
        return Problem(screens.count < 2
            ? "There's only one screen: \(names)." : "I don't know which screen “\(text)” is. The screens are: \(names).")
    }

    static func find(_ words: [String], _ screens: [Display], _ from: Int) -> Int? {
        func only(_ list: [Int]) -> Int? { list.count == 1 ? list[0] : nil }
        let all = Array(screens.indices)
        let order = sorted(screens)
        guard words.count == 1, let word = words.first else {
            // A name of more than one word, such as “dell u2720q”.
            return only(all.filter { Set(words).isSubset(of: Policy.words(screens[$0].name)) })
        }
        switch word {
        case "left", "leftmost", "right", "rightmost":
            let x = screens.map(\.area.midX), edge = word.hasPrefix("left") ? x.min() : x.max()
            return x.min() == x.max() ? nil : only(all.filter { x[$0] == edge })
        case "top", "upper", "above", "bottom", "lower", "below":
            let y = screens.map(\.area.midY), edge = ["top", "upper", "above"].contains(word) ? y.min() : y.max()
            return y.min() == y.max() ? nil : only(all.filter { y[$0] == edge })
        case "middle", "center", "centre": return screens.count == 3 ? order[1] : nil
        case "main", "primary": return only(all.filter { screens[$0].main })
        case "laptop", "built", "builtin", "internal", "mac", "macbook":
            return only(all.filter { screens[$0].name.lowercased().contains("built-in") })
        case "external": return only(all.filter { !screens[$0].name.lowercased().contains("built-in") })
        case "other": return screens.count == 2 ? 1 - from : nil
        case "next":
            guard screens.count > 1, let at = order.firstIndex(of: from) else { return nil }
            return order[(at + 1) % order.count]
        case "1", "first", "2", "second", "3", "third":
            let number = ["1": 0, "first": 0, "2": 1, "second": 1, "3": 2, "third": 2][word]!
            return order.indices.contains(number) ? order[number] : nil
        default: return only(all.filter { Policy.words(screens[$0].name).contains(word) })
        }
    }

    // From left to right.
    static func sorted(_ screens: [Display]) -> [Int] {
        screens.indices.sorted { (screens[$0].area.midX, screens[$0].area.midY) < (screens[$1].area.midX, screens[$1].area.midY) }
    }

    static func labels(_ screens: [Display]) -> [String] {
        sorted(screens).enumerated().map { place, index in
            var notes = ["screen \(place + 1)"]
            for side in ["left", "right"] where find([side], screens, 0) == index { notes.append(side) }
            if screens.count == 3, place == 1 { notes.append("middle") }
            if screens[index].main { notes.append("main") }
            return "\(screens[index].name) (\(notes.joined(separator: ", ")))"
        }
    }

    // What people call a screen, not its model: left, right, middle.
    static func plainName(_ index: Int, _ screens: [Display]) -> String {
        if screens.count < 2 { return "" }
        for side in ["left", "right"] where find([side], screens, 0) == index { return side }
        if screens.count == 3, sorted(screens)[1] == index { return "middle" }
        for side in ["top", "bottom"] where find([side], screens, 0) == index { return side }
        return screens[index].main ? "main" : "other"
    }

    // The screen that has most of the window.
    static func screen(of window: CGRect, _ screens: [Display]) -> Int {
        func shared(_ index: Int) -> CGFloat {
            let both = screens[index].area.intersection(window)
            return both.isNull ? 0 : both.width * both.height
        }
        return screens.indices.max { shared($0) < shared($1) } ?? 0
    }

    static func frame(_ window: CGRect, _ screens: [Display], from: Int, _ spot: Spot) -> CGRect {
        let area = screens[spot.screen ?? from].area, old = screens[from].area
        let half = CGSize(width: (area.width / 2).rounded(.down), height: (area.height / 2).rounded(.down))
        switch spot.part {
        case "left": return CGRect(x: area.minX, y: area.minY, width: half.width, height: area.height)
        case "right": return CGRect(x: area.maxX - half.width, y: area.minY, width: half.width, height: area.height)
        case "top": return CGRect(x: area.minX, y: area.minY, width: area.width, height: half.height)
        case "bottom": return CGRect(x: area.minX, y: area.maxY - half.height, width: area.width, height: half.height)
        case "fill": return area
        default: break
        }
        let size = CGSize(width: min(window.width, area.width), height: min(window.height, area.height))
        // The same place on the other screen: what was at the right edge stays there.
        func along(_ at: CGFloat, _ start: CGFloat, _ room: CGFloat, _ newStart: CGFloat, _ newRoom: CGFloat) -> CGFloat {
            let share = room > 1 ? min(max((at - start) / room, 0), 1) : 0.5
            return (newStart + share * max(newRoom, 0)).rounded()
        }
        if spot.part == "center" {
            return CGRect(origin: CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded()), size: size)
        }
        return CGRect(
            x: along(window.minX, old.minX, old.width - window.width, area.minX, area.width - size.width),
            y: along(window.minY, old.minY, old.height - window.height, area.minY, area.height - size.height),
            width: size.width, height: size.height)
    }

    // The one window that's meant, or nil. They come sorted, the front one first.
    static func pick(_ wanted: String, _ windows: [(app: String, title: String)]) -> Int? {
        let lower = wanted.lowercased().trimmingCharacters(in: .whitespaces)
        if let app = windows.firstIndex(where: { $0.app.lowercased() == lower }) { return app }
        let title = windows.indices.filter { windows[$0].title.lowercased() == lower }
        if title.count == 1 { return title[0] }
        let words = Set(Policy.words(wanted)).subtracting(["window", "the", "app", "my"])
        guard !words.isEmpty else { return nil }
        // “Kestrel” is Kestrel Browser. That's its front window.
        let apps = windows.indices.filter { words.isSubset(of: Policy.words(windows[$0].app)) }
        if let first = apps.first, Set(apps.map { windows[$0].app }).count == 1 { return first }
        let fits = windows.indices.filter { words.isSubset(of: Policy.words(windows[$0].app + " " + windows[$0].title)) }
        return fits.count == 1 ? fits[0] : nil
    }
}
