// Turns other sound down while it listens, such as a video, so that it hears you and
// not the video. Then it sets the volume back, also after a crash.
import CoreAudio
import Foundation

final class Quiet {
    static let shared = Quiet()
    private var users = Set<String>()
    private var before: Float = 0, lowered: Float = 0, device = AudioDeviceID(0)
    var isOn: Bool { !users.isEmpty && lowered < before }

    // All on the main thread. Everyone who asks for quiet also has to let go.
    func ask(_ who: String) {
        guard users.insert(who).inserted, users.count == 1 else { return }
        (before, lowered) = (0, 0)
        guard let output = Quiet.output(), Quiet.isUsed(output), let now = Quiet.volume(output), now > 0.01 else { return }
        device = output
        (before, lowered) = (now, Quiet.low(now))
        if let name = Quiet.name(output) { UserDefaults.standard.set(["device": name, "before": Double(now)], forKey: "loweredVolume") }
        Quiet.set(output, lowered)
        // Macs round it. This is what to compare with later.
        lowered = Quiet.volume(output) ?? lowered
    }

    func letGo(_ who: String) {
        guard users.remove(who) != nil, users.isEmpty else { return }
        defer { UserDefaults.standard.removeObject(forKey: "loweredVolume"); (before, lowered) = (0, 0) }
        guard before > 0, let now = Quiet.volume(device), Quiet.isOurs(now, lowered) else { return }
        Quiet.set(device, before)
    }

    func letAllGo() { for who in users { letGo(who) } }

    // It crashed or was stopped by force while it was quiet.
    static func repair() {
        defer { UserDefaults.standard.removeObject(forKey: "loweredVolume") }
        guard let old = UserDefaults.standard.dictionary(forKey: "loweredVolume"), let before = old["before"] as? Double,
            let output = output(), name(output) == old["device"] as? String, let now = volume(output), isOurs(now, low(Float(before))) else { return }
        set(output, Float(before))
    }

    static func low(_ volume: Float) -> Float { volume * 0.12 }
    // If you changed the volume meanwhile, yours stays.
    static func isOurs(_ now: Float, _ lowered: Float) -> Bool { abs(now - lowered) < 0.02 }

    // MARK: macOS

    private static func address(_ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func output() -> AudioDeviceID? {
        var at = address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }
    private static func isUsed(_ id: AudioDeviceID) -> Bool {
        var at = address(kAudioDevicePropertyDeviceIsRunningSomewhere), on = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &at, 0, nil, &size, &on) == noErr && on != 0
    }
    private static let main = AudioObjectPropertySelector(0x766D_7663)  // 'vmvc', the volume the keys change
    private static func volume(_ id: AudioDeviceID) -> Float? {
        var at = address(main, kAudioDevicePropertyScopeOutput), value = Float32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &at, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func set(_ id: AudioDeviceID, _ volume: Float) {
        var at = address(main, kAudioDevicePropertyScopeOutput), value = Float32(max(0, min(1, volume)))
        AudioObjectSetPropertyData(id, &at, 0, nil, 4, &value)
    }
    private static func name(_ id: AudioDeviceID) -> String? {
        var at = address(kAudioDevicePropertyDeviceUID), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(id, &at, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
