import AVFAudio
import Foundation

/// A value type suitable for displaying system voices in a native picker.
public struct SpeechVoiceOption: Identifiable, Sendable, Hashable {
    public let identifier: String
    public let name: String
    public let languageCode: String
    public let quality: Int

    public var id: String { identifier }
}

/// Text-to-speech backed by the voices currently available on this iPhone.
/// Voice availability and names are system-managed and can vary by device.
@MainActor
public final class NativeSpeechSynthesisService: NSObject, AVSpeechSynthesizerDelegate, VoiceSpeechOutput {
    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtterance: ObjectIdentifier?
    private var playbackCompletion: (@MainActor (SpeechPlaybackResult) -> Void)?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Returns the voices currently installed for a BCP-47 language tag such
    /// as `es-AR`, `en-US`, or `en-GB`.
    public func availableVoices(languageCode: String) -> [SpeechVoiceOption] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.caseInsensitiveCompare(languageCode) == .orderedSame }
            .map {
                SpeechVoiceOption(
                    identifier: $0.identifier,
                    name: $0.name,
                    languageCode: $0.language,
                    quality: $0.quality.rawValue
                )
            }
            .sorted { $0.quality > $1.quality }
    }

    /// Speaks using a selected installed voice when possible, then falls back
    /// to any available voice matching the requested locale.
    /// Returns `false` if the device has no voice for that locale.
    @discardableResult
    public func speak(
        _ text: String,
        languageCode: String,
        preferredVoiceIdentifier: String? = nil,
        rate: Float = AVSpeechUtteranceDefaultSpeechRate
    ) -> Bool {
        let cleanedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else { return true }

        let voices = AVSpeechSynthesisVoice.speechVoices()
        let selectedVoice = preferredVoiceIdentifier.flatMap { id in
            voices.first { $0.identifier == id && $0.language.caseInsensitiveCompare(languageCode) == .orderedSame }
        } ?? AVSpeechSynthesisVoice(language: languageCode)

        guard let selectedVoice else { return false }
        // Capture uses the record category. Switch explicitly after capture
        // cleanup so the synthesizer can play through the current output route.
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            return false
        }

        let utterance = AVSpeechUtterance(string: cleanedText)
        utterance.voice = selectedVoice
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        activeUtterance = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
        return true
    }

    func isAvailable(languageCode: String) -> Bool {
        AVSpeechSynthesisVoice(language: languageCode) != nil
    }

    func speakReply(_ text: String, languageCode: String) -> Bool {
        speak(text, languageCode: languageCode)
    }

    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool {
        stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(.failed)
            return false
        }
        playbackCompletion = completion
        guard speak(text, languageCode: languageCode) else {
            playbackCompletion = nil
            completion(.failed)
            return false
        }
        return true
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.complete(id, result: .finished) }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.complete(id, result: .cancelled) }
    }

    private func complete(_ id: ObjectIdentifier, result: SpeechPlaybackResult) {
        guard activeUtterance == id else { return }
        activeUtterance = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let completion = playbackCompletion
        playbackCompletion = nil
        completion?(result)
    }

    public var isSpeaking: Bool { synthesizer.isSpeaking }

    @discardableResult
    public func pause() -> Bool {
        synthesizer.pauseSpeaking(at: .word)
    }

    public func resume() {
        synthesizer.continueSpeaking()
    }

    public func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        if let id = activeUtterance { complete(id, result: .cancelled) }
    }
}
