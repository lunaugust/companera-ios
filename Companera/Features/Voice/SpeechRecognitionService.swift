import AVFAudio
import Foundation
import Speech
import OSLog

/// Creates a live, on-device transcription session. Speech model assets are
/// system-managed and may need to be downloaded once for each locale.
@MainActor
struct NativeSpeechRecognitionService: SpeechInput {
    func start(
        language: SpeechInputLanguage,
        installMissingAssets: Bool = true,
        onAssetProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> any SpeechSession {
        SpeechDiagnostics.stage("requesting-permission")
        try Task.checkCancellation()
        guard await Self.requestMicrophonePermission() else {
            throw SpeechServiceError.microphonePermissionDenied
        }

        try Task.checkCancellation()
        SpeechDiagnostics.stage("permission-granted")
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

        try Task.checkCancellation()
        SpeechDiagnostics.stage("assets-ready")
        return try await SpeechRecognitionSession(transcriber: transcriber).start()
    }

    nonisolated private static func requestMicrophonePermission() async -> Bool {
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
public final class SpeechRecognitionSession: SpeechSession {
    public let updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error>

    private let updateContinuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    private var audioEngine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputBridge: SpeechAudioInputBridge?
    private var resultTask: Task<Void, Never>?
    private var recognitionFailure: Error?
    private var isFinished = false
    private var cleanupTask: Task<Void, Never>?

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

    private var tapInstalled = false
    private var activatedAudioSession = false
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?

    fileprivate func start() async throws -> SpeechRecognitionSession {
        do {
            try Task.checkCancellation()
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: [])
            try audioSession.setActive(true)
            activatedAudioSession = true
            interruptionObserver = Self.observeInterruptions(self)
            routeObserver = Self.observeRouteLoss(self)
            SpeechDiagnostics.stage("audio-session-active")

            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
                  format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
                throw SpeechServiceError.audioInputUnavailable
            }
            try checkActive()
            let converter = AnalyzerInputConverter(analyzerFormat: format)
            let (inputSequence, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            self.analyzer = analyzer
            let bridge = SpeechAudioInputBridge(converter: converter, continuation: inputContinuation,
                                               onError: Self.conversionErrorHandler(self),
                                               onLevel: Self.audioLevelHandler(updateContinuation))
            inputBridge = bridge
            resultTask = Task { [weak self, transcriber] in
                do {
                    for try await result in transcriber.results {
                        try Task.checkCancellation()
                        self?.updateContinuation.yield(
                            .transcript(text: String(result.text.characters), isFinal: result.isFinal)
                        )
                    }
                    if self?.isFinished == false {
                        Task { @MainActor [weak self] in await self?.close(finalize: false) }
                    }
                } catch {
                    if !(error is CancellationError) { self?.recognitionFailure = error }
                    if self?.isFinished == false {
                        Task { @MainActor [weak self] in await self?.close(finalize: false, error: error) }
                    }
                }
            }
            try await analyzer.start(inputSequence: inputSequence)
            try checkActive()
            SpeechDiagnostics.stage("analyzer-started")

            let engine = AVAudioEngine()
            audioEngine = engine
            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate.isFinite, inputFormat.sampleRate > 0,
                  inputFormat.channelCount > 0 else {
                throw SpeechServiceError.audioInputUnavailable
            }
            SpeechDiagnostics.stage("input-format-validated")
            inputNode.installTap(onBus: 0, bufferSize: 1_024, format: inputFormat,
                                 block: AudioTapCallback.make(for: bridge))
            tapInstalled = true
            SpeechDiagnostics.stage("tap-installed")
            try engine.start()
            SpeechDiagnostics.stage("engine-started")
            return self
        } catch {
            SpeechDiagnostics.stage("startup-failed")
            await close(finalize: false, error: error)
            throw error
        }
    }

    private func checkActive() throws {
        try Task.checkCancellation()
        if isFinished { throw CancellationError() }
    }

    nonisolated private static func conversionErrorHandler(_ session: SpeechRecognitionSession) -> @Sendable (Error) -> Void {
        { [weak session] error in
            Task { @MainActor in await session?.close(finalize: false, error: error) }
        }
    }

    nonisolated private static func audioLevelHandler(
        _ continuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    ) -> @Sendable (Float) -> Void {
        { level in continuation.yield(.audioLevel(level)) }
    }

    nonisolated private static func observeInterruptions(_ session: SpeechRecognitionSession) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                               object: nil, queue: nil) { [weak session] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in await session?.cancel() }
        }
    }

    nonisolated private static func observeRouteLoss(_ session: SpeechRecognitionSession) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                               object: nil, queue: nil) { [weak session] notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in await session?.cancel() }
        }
    }

    public func finish() async { await close(finalize: true) }
    public func cancel() async { await close(finalize: false) }

    /// Every termination path releases the same owned resources exactly once.
    private func close(finalize: Bool, error: Error? = nil) async {
        if let cleanupTask { await cleanupTask.value; return }
        guard !isFinished else { return }
        isFinished = true
        let task = Task { await self.releaseResources(finalize: finalize, error: error) }
        cleanupTask = task
        await task.value
        cleanupTask = nil
    }

    private func releaseResources(finalize: Bool, error: Error?) async {
        if let engine = audioEngine {
            engine.stop()
            if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
        }
        tapInstalled = false
        audioEngine = nil
        var failure = error
        do { try inputBridge?.finish() } catch { failure = failure ?? error }
        if finalize && failure == nil {
            do {
                try await analyzer?.finalizeAndFinishThroughEndOfInput()
                await resultTask?.value
            } catch {
                failure = error
                await analyzer?.cancelAndFinishNow()
            }
        } else {
            await analyzer?.cancelAndFinishNow()
        }
        resultTask?.cancel()
        failure = failure ?? recognitionFailure
        if let failure { updateContinuation.finish(throwing: failure) }
        else { updateContinuation.finish() }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        if activatedAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        activatedAudioSession = false
        resultTask = nil
        analyzer = nil
        inputBridge = nil
        SpeechDiagnostics.stage("cleanup-complete")
    }

}

/// Serializes converter access between the real-time audio callback and stop().
private final class SpeechAudioInputBridge: AudioBufferSink, @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AnalyzerInputConverter
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private var isFinished = false
    private var conversionFailure: Error?
    private let onError: @Sendable (Error) -> Void
    private let onLevel: @Sendable (Float) -> Void
    private var lastLevelTime: TimeInterval = 0

    init(converter: AnalyzerInputConverter, continuation: AsyncStream<AnalyzerInput>.Continuation,
         onError: @escaping @Sendable (Error) -> Void,
         onLevel: @escaping @Sendable (Float) -> Void) {
        self.onError = onError
        self.onLevel = onLevel
        self.converter = converter
        self.continuation = continuation
    }

    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime?) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastLevelTime >= 0.1, let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            let count = Int(buffer.frameLength)
            let stride = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
            var sum: Float = 0
            for index in 0..<count {
                let sample = channel[index * stride]
                sum += sample * sample
            }
            onLevel(sqrt(sum / Float(count)))
            lastLevelTime = now
        }
        do {
            for input in try converter.convert(buffer, at: time) {
                continuation.yield(input)
            }
        } catch {
            continuation.finish()
            isFinished = true
            conversionFailure = error
            onError(error)
        }
    }

    func finish() throws {
        lock.lock()
        defer { lock.unlock() }
        if let conversionFailure { throw conversionFailure }
        guard !isFinished else { return }
        defer {
            isFinished = true
            continuation.finish()
        }
        for input in try converter.flush() { continuation.yield(input) }
    }
}

/// No transcript content is logged. The last stage plus commit and OS version
/// can be correlated with a crash or Jetsam report in the device console.
private enum SpeechDiagnostics {
    static let logger = Logger(subsystem: "app.companera.ios", category: "Microphone")
    static func stage(_ stage: String) {
        let build = Bundle.main.object(forInfoDictionaryKey: "CompaneraBuildCommit") as? String ?? "local"
        logger.notice("stage=\(stage, privacy: .public) commit=\(build, privacy: .public) os=\(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public)")
    }
}
