import Foundation
import Observation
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

    func description(for language: SpeechInputLanguage) -> String {
        if language == .englishUnitedStates {
            switch self {
            case .microphonePermissionDenied: return "Microphone access is needed. You can also type your message."
            case .speechUnavailable: return "Speech recognition is unavailable on this device."
            case .unsupportedLocale(let locale): return "Speech recognition is unavailable for \(locale)."
            case .speechAssetsNotInstalled(let locale): return "Speech assets for \(locale) are missing. Connect to the internet to install them, or type instead."
            case .audioInputUnavailable: return "No audio input is available."
            case .audioSetupFailed(let reason): return "Couldn't start the microphone: \(reason)"
            }
        }
        return errorDescription ?? "Error de voz"
    }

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

enum SpeechPlaybackResult: Sendable { case finished, cancelled, failed }

@MainActor
protocol VoiceSpeechOutput: SpeechOutput {
    func isAvailable(languageCode: String) -> Bool
    /// Delivers finish, cancellation, or startup failure for this utterance.
    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool
}

@MainActor
protocol DownloadableVoiceOutput: VoiceSpeechOutput {
    var isVoiceModelReady: Bool { get }
    func prepareInstalled() async
    func installVoiceModel(progress: @escaping @MainActor (VoiceModelPreparationUpdate) -> Void) async throws
}

enum VoiceModelPreparationUpdate: Sendable {
    case downloading(Double), verifying, preparing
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
            case .preparing, .listening:
                operationID = nil
                state = .muted
                return [.cancelCapture]
            default: return [] // A turn already finishing, or its reply, may complete.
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

/// Executes the state machine against the native services. All transitions are
/// main-actor isolated; audio processing remains in the capture service.
@MainActor @Observable
final class VoiceConversationCoordinator {
    private(set) var machine = VoiceConversationMachine()
    private(set) var level: Float = 0
    private(set) var errorMessage: String?
    private(set) var assetProgress: Double?
    private(set) var needsSpeechAssets = false
    var state: VoiceConversationMachine.State { machine.state }
    var transcript: String { machine.transcript }
    var muted: Bool { machine.muted }
    var recoverableTranscript: String { transcriptSubmitted ? "" : machine.transcript }

    private let input: any SpeechInput
    private let output: any VoiceSpeechOutput
    private let language: SpeechInputLanguage
    private let generate: @MainActor (String) async -> String?
    private let cancelGeneration: @MainActor () -> Void
    private var startup: Task<Void, Never>?
    private var capture: (any SpeechSession)?
    private var updates: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var generation: Task<Void, Never>?
    private var generationCleanup: Task<Void, Never>?
    private var detector = VoiceTurnDetector()
    private var installAssets = false
    private var transcriptSubmitted = false

    init(input: any SpeechInput, output: any VoiceSpeechOutput, language: SpeechInputLanguage,
         generate: @escaping @MainActor (String) async -> String?,
         cancelGeneration: @escaping @MainActor () -> Void) {
        self.input = input
        self.output = output
        self.language = language
        self.generate = generate
        self.cancelGeneration = cancelGeneration
    }

    func start(installMissingAssets: Bool = false) {
        let effects = machine.begin()
        guard !effects.isEmpty else { return }
        installAssets = installMissingAssets
        errorMessage = nil
        assetProgress = nil
        needsSpeechAssets = false
        guard output.isAvailable(languageCode: language.rawValue) else {
            if let id = machine.operationID {
                fail(id, message: message("No hay una voz instalada para este idioma.", "No voice is installed for this language."))
            }
            return
        }
        apply(effects)
    }
    func finishTurn() {
        guard let id = machine.operationID else { return }
        apply(machine.finishTurn(operation: id))
    }
    func setMuted(_ value: Bool) { apply(machine.setMuted(value)) }
    func interruptPlayback() { apply(machine.interruptPlayback()) }
    func interruptSession() {
        if machine.state == .generating { transcriptSubmitted = false }
        apply(machine.interruptSession())
    }
    func resume() { apply(machine.resume()) }
    func end() {
        if machine.state == .generating { transcriptSubmitted = false }
        apply(machine.end())
    }
    func endAndRecoverTranscript() -> String {
        end()
        return recoverableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func message(_ spanish: String, _ english: String) -> String {
        language == .spanishArgentina ? spanish : english
    }

    private func apply(_ effects: [VoiceConversationMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .startCapture(let id):
                transcriptSubmitted = false
                startCapture(id)
            case .finishCapture(let id): finishCapture(id)
            case .cancelCapture: cancelCapture()
            case .generate(let text, let id):
                transcriptSubmitted = true
                generation = Task { [weak self] in
                    guard let self else { return }
                    let reply = await self.generate(text)
                    guard self.machine.operationID == id else { return }
                    if let reply, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.apply(self.machine.generated(reply, operation: id))
                    }
                    else {
                        self.transcriptSubmitted = false
                        self.fail(id, message: self.message("No se pudo generar una respuesta.", "Couldn't generate a reply."))
                    }
                }
            case .cancelGeneration:
                let pending = generation
                let previous = generationCleanup
                pending?.cancel()
                generation = nil
                cancelGeneration()
                generationCleanup = Task {
                    await previous?.value
                    await pending?.value
                }
            case .speak(let reply, let id):
                let started = output.speakReply(reply, languageCode: language.rawValue) { [weak self] result in
                    guard let self, self.machine.operationID == id else { return }
                    switch result {
                    case .finished: self.apply(self.machine.playbackFinished(id))
                    case .cancelled: self.fail(id, message: self.message("Se interrumpió la reproducción de voz.", "Speech playback was interrupted."))
                    case .failed: self.fail(id, message: self.message("No se pudo reproducir la respuesta.", "Couldn't play the reply."))
                    }
                }
                if !started { fail(id, message: message("No hay una voz instalada para este idioma.", "No voice is installed for this language.")) }
            case .stopSpeaking: output.stop()
            }
        }
    }

    private func startCapture(_ id: UUID) {
        detector = VoiceTurnDetector()
        level = 0
        let previousCleanup = cleanup
        let previousGeneration = generationCleanup
        startup = Task { [weak self] in
            await previousCleanup?.value
            await previousGeneration?.value
            guard let self, self.machine.operationID == id, !Task.isCancelled else { return }
            do {
                let session = try await self.input.start(language: self.language, installMissingAssets: self.installAssets,
                                                         onAssetProgress: Self.assetProgressHandler(self, operation: id))
                guard self.machine.operationID == id, !Task.isCancelled else { await session.cancel(); return }
                self.capture = session
                _ = self.machine.captureStarted(id)
                self.updates = Task { [weak self] in
                    do {
                        for try await update in session.updates {
                            guard let self, self.machine.operationID == id else { break }
                            switch update {
                            case .transcript(let text, let isFinal):
                                self.machine.recognized(text, isFinal: isFinal, operation: id)
                                self.detector.observeTranscript(self.machine.transcript)
                            case .audioLevel(let value):
                                self.level = value
                                let now = ProcessInfo.processInfo.systemUptime
                                self.detector.observe(level: value, at: now)
                                if self.detector.shouldFinish(at: now) { self.finishTurn() }
                            }
                        }
                        guard let self, self.machine.operationID == id, self.machine.state == .listening else { return }
                        self.fail(id, message: self.message("Se interrumpió el micrófono.", "The microphone was interrupted."))
                    } catch {
                        guard let self, self.machine.operationID == id else { return }
                        self.fail(id, message: (error as? SpeechServiceError)?.description(for: self.language) ?? error.localizedDescription,
                                  needsSpeechAssets: Self.isMissingSpeechAssets(error))
                    }
                }
            } catch {
                guard self.machine.operationID == id, !(error is CancellationError) else { return }
                self.fail(id, message: (error as? SpeechServiceError)?.description(for: self.language) ?? error.localizedDescription,
                          needsSpeechAssets: Self.isMissingSpeechAssets(error))
            }
        }
    }

    nonisolated private static func assetProgressHandler(_ coordinator: VoiceConversationCoordinator,
                                                         operation id: UUID) -> @Sendable (Double) -> Void {
        { [weak coordinator] progress in
            Task { @MainActor in
                guard coordinator?.machine.operationID == id else { return }
                coordinator?.assetProgress = progress
            }
        }
    }

    private func finishCapture(_ id: UUID) {
        guard let session = capture else { fail(id, message: message("No se pudo finalizar la grabación.", "Couldn't finish recording.")); return }
        let updateTask = updates
        Task { [weak self] in
            await session.finish()
            await updateTask?.value
            guard let self, self.machine.operationID == id else { return }
            self.capture = nil
            self.updates = nil
            self.apply(self.machine.captureFinished(id))
        }
    }

    private func cancelCapture() {
        startup?.cancel()
        updates?.cancel()
        let pending = startup
        let session = capture
        let prior = cleanup
        startup = nil
        updates = nil
        capture = nil
        level = 0
        cleanup = Task {
            await prior?.value
            await pending?.value
            await session?.cancel()
        }
    }

    private static func isMissingSpeechAssets(_ error: Error) -> Bool {
        guard let error = error as? SpeechServiceError else { return false }
        if case .speechAssetsNotInstalled = error { return true }
        return false
    }

    private func fail(_ id: UUID, message: String, needsSpeechAssets: Bool = false) {
        guard machine.operationID == id else { return }
        errorMessage = message
        self.needsSpeechAssets = needsSpeechAssets
        apply(machine.fail(operation: id))
    }
}
