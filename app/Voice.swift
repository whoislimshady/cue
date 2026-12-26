// Hearing and speaking, both with what macOS has built in.
import AVFoundation
import Speech
import os

// What the microphone is like. Never what was said.
private let journal = Logger(subsystem: "local.screenagent.app", category: "listening")

// Turns speech into text. It stops by itself when you stop talking. All of its
// methods run on the main thread, and so do its answers.
final class Listener {
    let sound: Sound
    private var engine = AVAudioEngine()
    private var ears = Ears()
    private var reopened = 0
    private var changed: NSObjectProtocol?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Timer?
    private var heard = ""
    private var session = 0
    private(set) var hadMusic = false  // Other sound had to go quiet for it.
    var names: [String] = []  // Of your apps and browsers, so it writes those right.
    private var longest: Timer?
    private var tapped = false  // Touching the microphone earlier would ask for it.
    private var partial: (String) -> Void = { _ in }
    private var finished: (Result<String, Error>) -> Void = { _ in }

    init(_ sound: Sound) { self.sound = sound }

    static func isPrivate(_ language: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition
            ?? false
    }

    func start(
        language: String, partial: @escaping (String) -> Void,
        finished: @escaping (Result<String, Error>) -> Void
    ) {
        cancel()
        session += 1
        let mine = session
        self.partial = partial
        self.finished = finished
        SFSpeechRecognizer.requestAuthorization { status in
            AVCaptureDevice.requestAccess(for: .audio) { microphone in
                DispatchQueue.main.async {
                    guard mine == self.session else { return }
                    guard status == .authorized, microphone else {
                        self.end(.failure(Problem(
                            "Turn on Microphone and Speech Recognition for Cue in System Settings, under Privacy & Security.")))
                        return
                    }
                    do { try self.begin(language) } catch { self.end(.failure(error)) }
                }
            }
        }
    }

    private func begin(_ language: String) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
            recognizer.isAvailable
        else { throw Problem("Speech recognition isn't available for this language now.") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.contextualStrings = names
        self.request = request
        heard = ""
        reopened = 0
        Quiet.shared.ask("listening")
        try openMicrophone()
        waitForSilence(8)
        // Voices in the background can go on forever. You don't.
        longest = Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.end(.success(self.heard))
        }

        let mine = session
        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard mine == self.session else { return }
                if let text = text, !text.isEmpty, text != self.heard {
                    self.heard = text
                    self.partial(text)
                    self.waitForSilence(1.1)
                }
                if final {
                    self.end(.success(self.heard))
                } else if let error = error {
                    // “No speech detected” is only silence.
                    let silent = (error as NSError).domain == "kAFAssistantErrorDomain" && [203, 1110].contains((error as NSError).code)
                    self.end(self.heard.isEmpty && !silent ? .failure(error) : .success(self.heard))
                }
            }
        }
    }

    // A new engine each time: the microphone's format changes when a call begins or ends.
    private func openMicrophone() throws {
        guard let request = request else { return }
        closeMicrophone()
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw Problem("I can't find a microphone.")
        }
        let sound = self.sound
        let ears = Ears()
        self.ears = ears
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let voice = ears.mono(buffer)
            request.append(voice)
            let level = Listener.loudness(voice)
            DispatchQueue.main.async { sound.hear(level) }
        }
        tapped = true
        engine.prepare()
        try engine.start()
        journal.notice("microphone: \(format.channelCount) channels, \(format.sampleRate) Hz")
        let mine = session
        changed = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self = self, mine == self.session, !self.engine.isRunning, self.reopened < 4 else { return }
            self.reopened += 1
            do { try self.openMicrophone() } catch { self.end(.failure(error)) }
        }
    }

    private func closeMicrophone() {
        if let changed = changed { NotificationCenter.default.removeObserver(changed) }
        changed = nil
        guard tapped else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        tapped = false
        journal.notice("closed. loudest \(self.ears.loudest), gain \(self.ears.gain), words \(self.heard.isEmpty ? "none" : "yes", privacy: .public)")
    }

    private static func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum = 0.0
        for index in 0..<Int(buffer.frameLength) { sum += Double(samples[index] * samples[index]) }
        return Sound.level(rms: (sum / Double(buffer.frameLength)).squareRoot())
    }

    private func waitForSilence(_ seconds: TimeInterval) {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.end(.success(self.heard))
        }
    }

    private func end(_ result: Result<String, Error>) {
        let answer = finished
        hadMusic = Quiet.shared.isOn
        cancel()
        answer(result)
    }

    func cancel() {
        session += 1
        silence?.invalidate()
        silence = nil
        longest?.invalidate()
        longest = nil
        closeMicrophone()
        Quiet.shared.letGo("listening")
        sound.quiet()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        finished = { _ in }
        partial = { _ in }
    }
}

final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let voice = AVSpeechSynthesizer()
    private let sound: Sound
    private var finished: (() -> Void)?

    init(_ sound: Sound) {
        self.sound = sound
        super.init()
        voice.delegate = self
    }

    func say(_ text: String, language: String, finished: (() -> Void)? = nil) {
        stop()
        let words = AVSpeechUtterance(string: text)
        // Hindi text needs a Hindi voice, whatever language you speak.
        let hindi = text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        words.voice = Speaker.best(hindi ? "hi-IN" : language)
        self.finished = finished
        voice.speak(words)
    }

    // The most natural voice on this Mac: premium, then enhanced, then the small one
    // that every Mac has. A natural voice with another accent beats a robotic one.
    static func best(_ language: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.prefix(2) == language.prefix(2) }
        func rank(_ voice: AVSpeechSynthesisVoice) -> Int { voice.quality.rawValue * 2 + (voice.language == language ? 1 : 0) }
        guard let top = voices.max(by: { rank($0) < rank($1) }), top.quality != .default else {
            return AVSpeechSynthesisVoice(language: language)
        }
        return top
    }

    func stop() {
        finished = nil
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate) }
    }

    // Each word gives the bars a push.
    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance
    ) {
        DispatchQueue.main.async { self.sound.hear(min(1, 0.55 + Double(range.length) * 0.05)) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard !self.voice.isSpeaking else { return }
            let next = self.finished
            self.finished = nil
            next?()
        }
    }
}
