#if canImport(AVFoundation) && !os(macOS)
import AVFoundation
import Foundation

/// The guide's voice, on the iPhone and the Watch. It plays in headphones, and
/// out loud only when the person asks for it. Music dips while it speaks and
/// comes back after. No beeps: vibration counts the last three seconds.
@MainActor
public final class WorkoutAudio: NSObject {
    public enum Setting {
        public static let level = "workoutVoice"
        public static let outLoud = "workoutVoiceOutLoud"
    }

    public static var level: VoiceLevel {
        UserDefaults.standard.string(forKey: Setting.level).flatMap { VoiceLevel(rawValue: $0) } ?? .standard
    }

    private lazy var voice: AVSpeechSynthesizer = {
        let voice = AVSpeechSynthesizer()
        voice.delegate = self
        return voice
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

    public func stop() {
        voice.stopSpeaking(at: .immediate)
        close()
    }

    /// Music dips.
    private func open() -> Bool {
        #if DEBUG
        // Screen tests and pictures run on someone's Mac, and play through it.
        guard Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["-uiTest", "-demo"]) else { return false }
        #endif
        release?.cancel()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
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
}

extension WorkoutAudio: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.closeSoon() }
    }
}
#endif
