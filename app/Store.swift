// The AI: open models that run on this Mac, in Ollama. Nothing else.
import Foundation

struct Choice: Identifiable, Equatable {
    let id: String  // Its name in Ollama.
    let name: String
    let size: String
    let about: String
}

enum Service {
    static let suggested = "qwen3.5:4b"
    // Checked on 26 December 2026: open licences (Apache 2.0, and MIT for MiMo).
    // Bigger ones don't leave enough of 16 GB of memory for your apps.
    static let choices = [
        Choice(id: "qwen3.5:4b", name: "Fast", size: "3.4 GB",
            about: "Quick, and light on memory. Everything here is tested with it."),
        Choice(id: "qwen3.5:9b", name: "Smart", size: "6.6 GB",
            about: "The bigger version. Slower, and needs more memory. Not tested here yet."),
        Choice(id: "gemma4:e4b", name: "Gemma", size: "6.6 GB",
            about: "From Google, made for laptops. Not tested here yet."),
        Choice(id: "mimo-v2.6:9b", name: "MiMo", size: "6.6 GB",
            about: "From Xiaomi, made for agents and code. Not tested here yet."),
    ]
    static func size(_ model: String) -> String {
        choices.first { $0.id == model }.map { "about " + $0.size } ?? "a few GB"
    }
    static let base = "http://127.0.0.1:11434/v1"
}
