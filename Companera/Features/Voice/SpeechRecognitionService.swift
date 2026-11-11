import AVFAudio
import Foundation
import Speech

/// The app's two conversation languages. Speech recognition resolves these
/// language tags against the locales actually supported by the current device.
public enum SpeechInputLanguage: String, CaseIterable, Sendable {
    case spanishArgentina = "es-AR"
    case englishUnitedStates = "en-US"
}

public enum SpeechRecognitionUpdate: Sendable {
    case transcript(text: String, isFinal: Bool)
}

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

/// Creates a live, on-device transcription session. Speech model assets are
/// system-managed and may need to be downloaded once for each locale.
@MainActor
public enum NativeSpeechRecognitionService {
    public static func start(
        language: SpeechInputLanguage,
        installMissingAssets: Bool = true,
        onAssetProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> SpeechRecognitionSession {
        guard await requestMicrophonePermission() else {
            throw SpeechServiceError.microphonePermissionDenied
        }

        guard SpeechTranscriber.isAvailable else {
            throw SpeechServiceError.speechUnavailable
        }

        let requestedLocale = Locale(identifier: language.rawValue)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale),
              locale.language.languageCode?.identifier == requestedLocale.language.languageCode?.identifier else {
            throw SpeechServiceError.unsupportedLocale(language.rawValue)
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )

        let installed = await SpeechTranscriber.installedLocales.contains {
            Locale.canonicalIdentifier(from: $0.identifier)
                == Locale.canonicalIdentifier(from: locale.identifier)
        }
        if !installed {
            guard installMissingAssets else {
                throw SpeechServiceError.speechAssetsNotInstalled(locale.identifier)
            }
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                throw SpeechServiceError.speechAssetsNotInstalled(locale.identifier)
            }

            let progressTask = Task.detached {
                while !Task.isCancelled {
                    onAssetProgress?(request.progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { progressTask.cancel() }
            try await request.downloadAndInstall()
            onAssetProgress?(1)
        }

        return try await SpeechRecognitionSession(transcriber: transcriber).start()
    }

    private static func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

/// One live microphone/transcription turn. Consume `updates` for changing and
/// finalized transcript segments, then call `finish()` when the user is done.
@MainActor
public final class SpeechRecognitionSession {
    public let updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error>

    private let updateContinuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    private var audioEngine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputBridge: SpeechAudioInputBridge?
    private var resultTask: Task<Void, Never>?
    private var isFinished = false

    fileprivate init(transcriber: SpeechTranscriber) {
        let pair = AsyncThrowingStream<SpeechRecognitionUpdate, Error>.makeStream()
        updates = pair.stream
        updateContinuation = pair.continuation
        self.transcriber = transcriber
        pair.continuation.onTermination = { [weak self] _ in
            Task { @MainActor in await self?.cancel() }
        }
    }

    private var transcriber: SpeechTranscriber

    fileprivate func start() async throws -> SpeechRecognitionSession {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: [])
        try audioSession.setActive(true)

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            throw SpeechServiceError.audioInputUnavailable
        }
        let converter = AnalyzerInputConverter(analyzerFormat: format)
        let (inputSequence, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        resultTask = Task { [weak self, transcriber] in
            do {
                for try await result in transcriber.results {
                    guard !Task.isCancelled else { return }
                    self?.updateContinuation.yield(
                        .transcript(text: String(result.text.characters), isFinal: result.isFinal)
                    )
                }
            } catch {
                self?.updateContinuation.finish(throwing: error)
            }
        }

        try await analyzer.start(inputSequence: inputSequence)

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        guard inputNode.inputFormat(forBus: 0).channelCount > 0 else {
            throw SpeechServiceError.audioInputUnavailable
        }

        let bridge = SpeechAudioInputBridge(converter: converter, continuation: inputContinuation)
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: nil) { buffer, time in
            bridge.append(buffer, at: time)
        }
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw SpeechServiceError.audioSetupFailed(error.localizedDescription)
        }

        audioEngine = engine
        inputBridge = bridge
        return self
    }

    /// Stops capture, flushes the converter, and waits for final transcript results.
    public func finish() async {
        guard !isFinished else { return }
        isFinished = true
        stopAudioCapture()
        inputBridge?.finish()
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
            await resultTask?.value
            updateContinuation.finish()
        } catch {
            updateContinuation.finish(throwing: error)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearSession()
    }

    /// Cancels capture and discards any unfinished transcription result.
    public func cancel() async {
        guard !isFinished else { return }
        isFinished = true
        stopAudioCapture()
        inputBridge?.finish()
        await analyzer?.cancelAndFinishNow()
        resultTask?.cancel()
        updateContinuation.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearSession()
    }

    private func stopAudioCapture() {
        guard let audioEngine else { return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        self.audioEngine = nil
    }

    private func clearSession() {
        resultTask = nil
        analyzer = nil
        inputBridge = nil
    }
}

/// Serializes converter access between the real-time audio callback and stop().
private final class SpeechAudioInputBridge: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AnalyzerInputConverter
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var isFinished = false

    init(converter: AnalyzerInputConverter, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        self.converter = converter
        self.continuation = continuation
    }

    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime?) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }
        do {
            for input in try converter.convert(buffer, at: time) {
                continuation.yield(input)
            }
        } catch {
            continuation.finish()
            isFinished = true
        }
    }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }
        do {
            for input in try converter.flush() {
                continuation.yield(input)
            }
        } catch {
            // The input sequence is still closed; the transcriber reports any
            // resulting analysis failure through its result stream.
        }
        isFinished = true
        continuation.finish()
    }
}
