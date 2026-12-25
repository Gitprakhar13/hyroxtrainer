#if canImport(AVFoundation) && !os(macOS)
import AVFoundation
import Foundation

/// The guide's voice and beeps, on the iPhone and the Watch. The voice plays
/// in headphones, and out loud only when the person asks for it. Music dips
/// while it speaks and comes back after.
@MainActor
public final class WorkoutAudio: NSObject {
    public enum Beep: Sendable {
        /// Three, two and one second left.
        case tick
        /// The step begins.
        case go
    }

    public enum Setting {
        public static let level = "workoutVoice"
        public static let outLoud = "workoutVoiceOutLoud"
    }

    public static var level: VoiceLevel {
        UserDefaults.standard.string(forKey: Setting.level).flatMap { VoiceLevel(rawValue: $0) } ?? .full
    }

    private lazy var voice: AVSpeechSynthesizer = {
        let voice = AVSpeechSynthesizer()
        voice.delegate = self
        return voice
    }()
    private lazy var players: [Bool: AVAudioPlayer] = {
        var players: [Bool: AVAudioPlayer] = [:]
        players[false] = try? AVAudioPlayer(data: Self.tone(880, seconds: 0.1))
        players[true] = try? AVAudioPlayer(data: Self.tone(1320, seconds: 0.3))
        return players
    }()
    private var release: Task<Void, Never>?

    public override init() { super.init() }

    public static var hasHeadphones: Bool {
        let types: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { types.contains($0.portType) }
    }

    private var isHeard: Bool { Self.hasHeadphones || UserDefaults.standard.bool(forKey: Setting.outLoud) }

    /// Says a line, in place of any line still being said.
    public func say(_ line: String) {
        guard isHeard, Self.level != .off, open() else { return }
        if voice.isSpeaking { voice.stopSpeaking(at: .immediate) }
        let words = AVSpeechUtterance(string: line)
        // The words are English whatever the phone's language is.
        words.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(words)
    }

    public func beep(_ beep: Beep) {
        #if os(watchOS)
        // The Watch taps the wrist instead.
        guard isHeard else { return }
        #endif
        guard Self.level != .off, open(), let player = players[beep == .go] else { return }
        player.currentTime = 0
        player.play()
        closeSoon()
    }

    public func stop() {
        voice.stopSpeaking(at: .immediate)
        close()
    }

    /// In headphones the music dips. On the phone's own speaker the beeps play
    /// along with it, and the silent switch turns them off.
    private func open() -> Bool {
        #if DEBUG
        // Screen tests and pictures run on someone's Mac, and play through it.
        guard Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["-uiTest", "-demo"]) else { return false }
        #endif
        release?.cancel()
        let session = AVAudioSession.sharedInstance()
        do {
            if isHeard {
                try session.setCategory(.playback, mode: .default, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            } else {
                try session.setCategory(.ambient)
            }
            try session.setActive(true)
            return true
        } catch {
            return false
        }
    }

    /// Lets the music back up once nothing more is about to play.
    private func closeSoon() {
        release?.cancel()
        release = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled, let self, !self.voice.isSpeaking else { return }
            self.close()
        }
    }

    private func close() {
        release?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// A short beep as a sound file in memory, with soft ends so it doesn't click.
    nonisolated static func tone(_ frequency: Double, seconds: Double) -> Data {
        let rate = 22_050
        let count = Int(Double(rate) * seconds)
        var sound = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { sound.append(contentsOf: $0) } }
        sound.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2))
        sound.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16))
        put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        sound.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
        for i in 0..<count {
            let edge = min(1, Double(min(i, count - i)) / (Double(rate) * 0.01))
            put(Int16(sin(2 * .pi * frequency * Double(i) / Double(rate)) * edge * 16_000))
        }
        return sound
    }
}

extension WorkoutAudio: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.closeSoon() }
    }
}
#endif
