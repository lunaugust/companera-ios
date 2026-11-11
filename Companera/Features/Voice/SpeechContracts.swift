import Foundation
#if canImport(AVFAudio)
import AVFAudio
#endif

public enum SpeechServiceError: LocalizedError, Sendable {
    case microphonePermissionDenied
    case speechUnavailable
    case unsupportedLocale(String)
    case speechAssetsNotInstalled(String)
    case audioInputUnavailable
    case audioSetupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            "Se necesita permiso para usar el micrófono. También podés escribir tu mensaje."
        case .speechUnavailable:
            "El reconocimiento de voz no está disponible en este dispositivo."
        case .unsupportedLocale(let locale):
            "El reconocimiento de voz no está disponible para \(locale) en este dispositivo."
        case .speechAssetsNotInstalled(let locale):
            "Faltan los recursos de voz para \(locale). Conectate a internet para instalarlos o escribí tu mensaje."
        case .audioInputUnavailable:
            "No se encontró una entrada de audio disponible."
        case .audioSetupFailed(let reason):
            "No se pudo iniciar el micrófono: \(reason)"
        }
    }
}

public enum SpeechInputLanguage: String, CaseIterable, Sendable {
    case spanishArgentina = "es-AR"
    case englishUnitedStates = "en-US"
}

public enum SpeechRecognitionUpdate: Sendable {
    case transcript(text: String, isFinal: Bool)
    /// Throttled RMS level from the audio tap, measured on its callback queue.
    case audioLevel(Float)
}

@MainActor
protocol SpeechSession: AnyObject, Sendable {
    var updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error> { get }
    func finish() async
    func cancel() async
}

@MainActor
protocol SpeechInput {
    func start(language: SpeechInputLanguage, installMissingAssets: Bool,
               onAssetProgress: (@Sendable (Double) -> Void)?) async throws -> any SpeechSession
}

@MainActor
protocol SpeechOutput {
    func stop()
    func speakReply(_ text: String, languageCode: String) -> Bool
}

enum SpeechPlaybackResult: Sendable { case finished, cancelled }

@MainActor
protocol VoiceSpeechOutput: SpeechOutput {
    /// The completion is delivered exactly once for a successfully started utterance.
    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool
}

enum RecordingState { case idle, preparing, recording, stopping }

struct TranscriptAccumulator {
    private var finalized = ""
    private var partial = ""
    mutating func append(_ text: String, isFinal: Bool) -> String {
        if isFinal {
            finalized = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ")
            partial = ""
        } else { partial = text }
        return [finalized, partial].filter { !$0.isEmpty }.joined(separator: " ")
    }
}


#if canImport(AVFAudio)
/// Created outside any actor so the system may invoke the block on its audio
/// service queue. The sink owns synchronization and must never touch UI state.
protocol AudioBufferSink: Sendable {
    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime?)
}

enum AudioTapCallback {
    nonisolated static func make(for sink: any AudioBufferSink) -> AVAudioNodeTapBlock {
        { buffer, time in sink.append(buffer, at: time) }
    }
}
#endif

/// Session intent is kept separate from the current service operation. Tokens
/// identify both a voice session and one capture/playback operation, so a late
/// callback cannot revive a session or submit the same turn twice.
struct VoiceConversationMachine {
    enum State: Equatable {
        case ended, preparing, listening, finishingTurn, generating, speaking
        case muted, interrupted, failed
    }
    enum Effect: Equatable {
        case startCapture(UUID)
        case finishCapture(UUID)
        case cancelCapture
        case generate(String, UUID)
        case cancelGeneration
        case speak(String, UUID)
        case stopSpeaking
    }

    private(set) var state: State = .ended
    private(set) var sessionID: UUID?
    private(set) var operationID: UUID?
    private(set) var muted = false
    private(set) var transcript = ""
    private var accumulated = TranscriptAccumulator()

    mutating func begin() -> [Effect] {
        guard state == .ended || state == .failed else { return [] }
        sessionID = UUID()
        muted = false
        transcript = ""
        return prepareCapture()
    }

    private mutating func prepareCapture() -> [Effect] {
        guard sessionID != nil, !muted else { state = .muted; return [] }
        accumulated = TranscriptAccumulator()
        transcript = ""
        let id = UUID()
        operationID = id
        state = .preparing
        return [.startCapture(id)]
    }

    mutating func captureStarted(_ id: UUID) -> [Effect] {
        guard operationID == id, state == .preparing, sessionID != nil, !muted else { return [] }
        state = .listening
        return []
    }

    mutating func recognized(_ text: String, isFinal: Bool, operation id: UUID) {
        guard operationID == id, state == .listening || state == .finishingTurn else { return }
        transcript = accumulated.append(text, isFinal: isFinal)
    }

    /// Final recognition segments are accumulated, never submitted by themselves.
    mutating func finishTurn(operation id: UUID) -> [Effect] {
        guard operationID == id, state == .listening else { return [] }
        state = .finishingTurn
        return [.finishCapture(id)]
    }

    /// Call only after recognition has finished and its capture resources are released.
    mutating func captureFinished(_ id: UUID) -> [Effect] {
        guard operationID == id, state == .finishingTurn, sessionID != nil else { return [] }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return prepareCapture() }
        let generation = UUID()
        operationID = generation
        state = .generating
        return [.generate(text, generation)]
    }

    mutating func generated(_ reply: String, operation id: UUID) -> [Effect] {
        guard operationID == id, state == .generating, sessionID != nil else { return [] }
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state = .failed; operationID = nil; return []
        }
        let playback = UUID()
        operationID = playback
        state = .speaking
        return [.speak(reply, playback)]
    }

    mutating func playbackFinished(_ id: UUID) -> [Effect] {
        guard operationID == id, state == .speaking, sessionID != nil else { return [] }
        operationID = nil
        return prepareCapture()
    }

    mutating func interruptPlayback() -> [Effect] {
        guard state == .speaking, sessionID != nil else { return [] }
        operationID = nil
        return [.stopSpeaking] + prepareCapture()
    }

    mutating func setMuted(_ value: Bool) -> [Effect] {
        guard sessionID != nil, muted != value else { return [] }
        muted = value
        if value {
            switch state {
            case .preparing, .listening, .finishingTurn:
                operationID = nil
                state = .muted
                return [.cancelCapture]
            default: return [] // An in-flight reply is allowed to finish.
            }
        }
        if state == .muted { return prepareCapture() }
        return []
    }

    mutating func interruptSession() -> [Effect] {
        guard sessionID != nil, state != .interrupted else { return [] }
        operationID = nil
        state = .interrupted
        return [.cancelCapture, .cancelGeneration, .stopSpeaking]
    }

    mutating func resume() -> [Effect] {
        guard sessionID != nil, state == .interrupted else { return [] }
        return prepareCapture()
    }

    mutating func fail(operation id: UUID) -> [Effect] {
        guard sessionID != nil, operationID == id else { return [] }
        operationID = nil
        state = .failed
        return [.cancelCapture, .cancelGeneration, .stopSpeaking]
    }

    mutating func end() -> [Effect] {
        guard sessionID != nil else { return [] }
        sessionID = nil
        operationID = nil
        muted = false
        state = .ended
        return [.cancelCapture, .cancelGeneration, .stopSpeaking]
    }
}

/// Threshold and silence duration must be calibrated on real devices. A turn
/// can end only after non-silent audio and usable recognized text; a finalized
/// recognition segment alone is not an end-of-turn signal.
struct VoiceTurnDetector {
    var silenceInterval: TimeInterval = 1.2
    var activityThreshold: Float = 0.02
    private(set) var lastActivity: TimeInterval?
    private(set) var hasTranscript = false

    mutating func observe(level: Float, at time: TimeInterval) {
        guard level.isFinite, time.isFinite else { return }
        if level >= activityThreshold { lastActivity = time }
    }

    mutating func observeTranscript(_ text: String) {
        hasTranscript = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func shouldFinish(at time: TimeInterval) -> Bool {
        guard hasTranscript, let lastActivity, time.isFinite, time >= lastActivity else { return false }
        return time - lastActivity >= silenceInterval
    }
}
