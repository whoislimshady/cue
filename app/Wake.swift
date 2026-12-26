// “Hey Cue”. It waits for those words, on this Mac only. While it's quiet, it only looks at
// how loud it is, which costs next to nothing. When somebody speaks, macOS turns that
// speech into text here, and unless it holds the words, the text is dropped at once.
// Nothing is recorded, saved, logged or sent.
import AVFoundation
import Speech
import os

enum Wake {
    // The text after the words, or nil. Speech recognition writes “Cue” in many ways.
    static func command(_ heard: String) -> String? {
        let name = #"(?:cue|queue|q|kew|kyu|cu|क्यू|क्यु)"#
        let words = #"(?:^|[^\p{L}])(?:hey|hay|hi|he|ok|okay|a|हे|हाय|है|ओके),? ?"# + name + #"(?![\p{L}\p{M}\d])[ ,.!?]*"#
        guard let found = heard.range(of: words, options: [.regularExpression, .caseInsensitive]) else { return nil }
        // “A queue at the bank” isn't for Cue. “A Q” only counts at the start.
        let said = heard[found].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
        if said.hasPrefix("a "), found.lowerBound != heard.startIndex || said.hasSuffix("queue") { return nil }
        return String(heard[found.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
    }

    // Only the word itself, so a sentence with “stop” in it doesn't count.
    static func stops(_ heard: String) -> Bool {
        let words = Policy.words(command(heard) ?? heard)
        return !words.isEmpty && words.count <= 3 && Dialog.saysStop(words.joined(separator: " ")) || ["cancel", "cancel that", "cancel it"].contains(words.joined(separator: " "))
    }
}

// A conversation by voice. It goes on after each answer, until you end it or stay silent.
struct Turns {
    enum Next: Equatable { case act, again, rest, bye }
    var on = false
    private var silent = 0
    // music: other sound had to go quiet for this. It shouldn't stay so for long.
    mutating func heard(_ text: String, music: Bool) -> Next {
        if text.isEmpty {
            silent += 1
            if on, silent < (music ? 1 : 3) { return .again }
            (on, silent) = (false, 0)
            return .rest
        }
        silent = 0
        guard Turns.isBye(text) else { return .act }
        on = false
        return .bye
    }
    static func isBye(_ text: String) -> Bool {
        Wake.stops(text) || ["bye", "goodbye", "bye bye", "that's all", "thats all", "that is all", "stop listening", "end the conversation", "बस"].contains(text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!")))
    }
}

// Knows when somebody starts and stops speaking, from the loudness alone.
struct Gate {
    private(set) var open = false
    private var floor: Float = 0.003, loud = 0, quiet = 0.0
    mutating func hear(_ level: Float, _ seconds: Double) {
        if open {
            quiet = level > floor * 2 ? 0 : quiet + seconds
            if quiet > 1.1 { open = false; loud = 0 }
        } else {
            // The room's own noise. It follows slowly, so that speech doesn't become the noise.
            floor = min(0.05, max(0.0008, floor * 0.98 + min(level, floor * 3) * 0.02))
            loud = level > floor * 3 ? loud + 1 : 0
            if loud >= 2 { open = true; quiet = 0 }
        }
    }
}

// Only that it waits, never what was heard.
private let journal = Logger(subsystem: "local.screenagent.app", category: "waiting")

// All on the main thread, apart from the microphone's own.
final class Waker {
    private var engine: AVAudioEngine?
    private var changed: NSObjectProtocol?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var session = 0, turn = 0
    private var limit: Timer?, silence: Timer?
    private var early: [AVAudioPCMBuffer] = []  // The last half second, so the first word isn't cut off.
    private var gate = Gate()
    private var recent: [AVAudioPCMBuffer] = []
    var stopsToo = false  // Also “stop”, while it works.
    private(set) var isOn = false
    private var woken: (String) -> Void = { _ in }, stopped: () -> Void = {}, called: () -> Void = {}

    // called: as soon as the words are heard. woken: with the rest of what you said.
    func start(language: String, called: @escaping () -> Void, woken: @escaping (String) -> Void, stopped: @escaping () -> Void) -> Bool {
        stop()
        // Never with a recognizer that would send your voice away.
        guard let recognizer = Waker.offline(language), recognizer.isAvailable else { return false }
        self.recognizer = recognizer
        self.called = called
        self.woken = woken
        self.stopped = stopped
        session += 1
        isOn = openMicrophone()
        return isOn
    }

    // Your language if this Mac understands it offline, else English, which knows the words too.
    static func offline(_ language: String) -> SFSpeechRecognizer? {
        for name in [language, "en-US", "en-GB", "en-IN", "en-AU"] {
            if let one = SFSpeechRecognizer(locale: Locale(identifier: name)), one.supportsOnDeviceRecognition { return one }
        }
        return nil
    }

    private func openMicrophone() -> Bool {
        let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0), mine = session
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        let ears = Ears()
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            let voice = ears.mono(buffer)
            guard let copy = Waker.copy(voice) else { return }
            DispatchQueue.main.async { [weak self] in self?.hear(copy, mine) }
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); return false }
        self.engine = engine
        journal.notice("waiting for the words: \(format.channelCount) channels, offline")
        // A call began or ended. Then the microphone is another one.
        changed = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self = self, mine == self.session else { return }
            self.stop()  // The app starts it again in a moment.
        }
        return true
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let from = buffer.floatChannelData, let new = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength), let to = new.floatChannelData else { return nil }
        new.frameLength = buffer.frameLength
        for channel in 0..<Int(buffer.format.channelCount) where buffer.stride == 1 || channel == 0 { memcpy(to[channel], from[channel], Int(buffer.frameLength) * buffer.stride * MemoryLayout<Float>.size) }
        return new
    }

    private func hear(_ buffer: AVAudioPCMBuffer, _ mine: Int) {
        guard mine == session, isOn, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i * buffer.stride] * samples[i * buffer.stride] }
        let was = gate.open, seconds = Double(buffer.frameLength) / buffer.format.sampleRate
        gate.hear((sum / Float(buffer.frameLength)).squareRoot(), seconds)
        if gate.open, !was { listen(buffer.format) }
        recent.append(buffer)
        while Double(recent.count) * seconds > 2 { recent.removeFirst() }
        if let request = request { request.append(buffer) } else {
            early.append(buffer)
            while early.count > max(2, Int(0.6 / max(seconds, 0.01))) { early.removeFirst() }
        }
        if !gate.open, was { request?.endAudio(); close(after: 1) }
    }

    private func listen(_ format: AVAudioFormat) {
        guard task == nil, let recognizer = recognizer else { return }
        turn += 1
        let mine = turn, request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["Hey Cue", "Hey Q"]
        early.forEach(request.append)
        early = []
        self.request = request
        var rest: String?, told = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? "", final = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self = self, mine == self.turn, self.isOn else { return }
                if self.stopsToo, Wake.stops(text) { self.drop(); return self.stopped() }
                if let command = Wake.command(text), command != rest || final {
                    if !told { told = true; self.limit?.invalidate(); Quiet.shared.ask("called"); self.called() }
                    rest = command
                    // What comes after the words belongs to it, until you pause.
                    self.silence?.invalidate()
                    self.silence = Timer.scheduledTimer(withTimeInterval: command.isEmpty ? 0.7 : 1.1, repeats: false) { [weak self] _ in
                        guard let self = self, mine == self.turn else { return }
                        let said = rest ?? ""
                        self.drop()
                        self.woken(said)
                    }
                    return
                }
                if error != nil || final, !told { self.drop() }
            }
        }
        // Somebody who talks on and on, such as a video: start again, with the last two
        // seconds, so that “Hey Cue” isn't cut in half.
        limit = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self = self, self.isOn else { return }
            let last = self.recent, gate = self.gate
            self.drop()
            guard gate.open else { return }
            self.gate = gate
            self.early = last
            self.listen(format)
        }
    }

    private func close(after seconds: TimeInterval) {
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self = self, mine == self.turn, self.silence?.isValid != true else { return }
            self.drop()
        }
    }

    // Forgets what it heard.
    private func drop() {
        turn += 1
        limit?.invalidate()
        silence?.invalidate()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        early = []
        recent = []
        gate = Gate()
        Quiet.shared.letGo("called")
    }

    func stop() {
        session += 1
        isOn = false
        drop()
        if let changed = changed { NotificationCenter.default.removeObserver(changed) }
        changed = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
