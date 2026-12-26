// While another app is in a call, macOS can hand over the Mac's microphones raw:
// three quiet channels instead of one good one. Speech recognition makes nothing of
// that. So this takes the channel that hears you best, and makes it loud enough.
import AVFoundation

// Used by one listening session, always on the microphone's own thread.
final class Ears {
    private var energy: [Float] = []
    private var best = 0
    private var level: Float = 0.004
    private(set) var loudest: Float = 0  // For the log. No sound is kept.
    private(set) var gain: Float = 1

    func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let channels = Int(buffer.format.channelCount), count = Int(buffer.frameLength)
        guard let data = buffer.floatChannelData, count > 0 else { return buffer }
        func strength(_ channel: Int) -> Float {
            var sum: Float = 0
            let step = buffer.stride, samples = data[channel]
            for i in 0..<count { sum += samples[i * step] * samples[i * step] }
            return (sum / Float(count)).squareRoot()
        }
        let now = (0..<channels).map(strength)
        loudest = max(loudest, now.max() ?? 0)
        guard channels > 1,
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
            let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let out = result.floatChannelData?[0]
        else { return buffer }
        if energy.count != channels { energy = now }
        for i in 0..<channels { energy[i] = energy[i] * 0.9 + now[i] * 0.1 }
        // It changes only for a clearly better one: each change is a small click.
        if let top = energy.indices.max(by: { energy[$0] < energy[$1] }), energy[top] > energy[best] * 1.5 { best = top }
        level = max(now[best], level * 0.997, 0.002)
        let wanted = min(max(0.08 / level, 1), 30), before = gain
        gain += (wanted - gain) * (wanted < gain ? 0.6 : 0.2)
        let step = buffer.stride, samples = data[best]
        for i in 0..<count {
            let now = before + (gain - before) * Float(i) / Float(count)
            out[i] = max(-1, min(1, samples[i * step] * now))
        }
        result.frameLength = buffer.frameLength
        return result
    }
}
