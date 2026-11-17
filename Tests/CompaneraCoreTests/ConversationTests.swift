import Foundation
import Testing
@testable import CompaneraCore

@Test func repetitionGuardStopsLongRepeatedPhrases() {
    let phrase = "Hola, cómo estás? Hola, soy Sos Compañera. "
    let result = ReplyRepetitionGuard.trimmedLoop(in: "Estoy bien. " + String(repeating: phrase, count: 3))
    #expect(result == ("Estoy bien. " + phrase).trimmingCharacters(in: .whitespacesAndNewlines))
}

@Test func repetitionGuardPreservesOrdinaryRepetitionAndUnicode() {
    let phrase = "Me alegra verte, ¿cómo estás? "
    #expect(ReplyRepetitionGuard.trimmedLoop(in: String(repeating: phrase, count: 2)) == nil)
    #expect(ReplyRepetitionGuard.trimmedLoop(in: "Sí, sí, sí. 😊 Gracias por contarme cómo te sentís.") == nil)
    let unicodePhrase = "😊 Hoy fue un día difícil, pero mañana será mejor. "
    #expect(ReplyRepetitionGuard.trimmedLoop(in: String(repeating: unicodePhrase, count: 3)) == unicodePhrase.trimmingCharacters(in: .whitespacesAndNewlines))
}

@Test func contextPreservesInstructionsAndQuestion() throws {
    let exchange = CompletedExchange(user: String(repeating: "a", count: 2000), assistant: String(repeating: "b", count: 2000))
    let request = ChatRequest(instructions: "Respond in Spanish", approvedNotes: [ApprovedNote(name: "Perfil", text: "reference")],
                              history: [exchange, CompletedExchange(user: "Hola", assistant: "Hola, ¿cómo estás?")],
                              latestMessage: "Necesito consejos")
    let trimmed = try request.budgeted()
    #expect(trimmed.history == [CompletedExchange(user: "Hola", assistant: "Hola, ¿cómo estás?")])
    #expect(trimmed.latestMessage == "Necesito consejos")
    #expect(trimmed.instructions == request.instructions)
    #expect(trimmed.approvedNotes == request.approvedNotes)
    #expect(trimmed.inputTokenUpperBound + ChatRequest.outputTokenLimit <= 4096)
}

@Test func removesWholeExchangesBeforeReducingNotes() throws {
    let request = ChatRequest(instructions: "instructions", approvedNotes: [ApprovedNote(name: "Perfil", text: String(repeating: "ñ", count: 3000))],
                              history: [CompletedExchange(user: "old", assistant: "reply")], latestMessage: "question")
    let result = try request.budgeted()
    #expect(result.history.isEmpty)
    #expect(result.approvedNotes[0].text.utf8.count < request.approvedNotes[0].text.utf8.count)
    #expect(result.inputTokenUpperBound <= ChatRequest.inputTokenLimit)
    #expect(result.latestMessage == request.latestMessage)
    #expect(result.instructions == request.instructions)
}

@Test func keepsLongMessagesAndRejectsOversizedUnicode() throws {
    let text = String(repeating: "a", count: 1500)
    let request = ChatRequest(instructions: "instructions", approvedNotes: [], history: [], latestMessage: text)
    #expect(try request.budgeted().latestMessage == text)
    let oversized = ChatRequest(instructions: "instructions", approvedNotes: [], history: [], latestMessage: String(repeating: "😀", count: 1000))
    #expect(throws: LocalModelError.self) { try oversized.budgeted() }
}

@Test func transcriptAccumulatesFinalSegmentsAndReplacesPartial() {
    var transcript = TranscriptAccumulator()
    #expect(transcript.append("Hola", isFinal: false) == "Hola")
    #expect(transcript.append("Hola amiga.", isFinal: true) == "Hola amiga.")
    #expect(transcript.append("Necesito", isFinal: false) == "Hola amiga. Necesito")
    #expect(transcript.append("Necesito consejos", isFinal: false) == "Hola amiga. Necesito consejos")
    #expect(transcript.append("Necesito consejos.", isFinal: true) == "Hola amiga. Necesito consejos.")
}

@MainActor
private final class ModelStub: ChatModel {
    var requests: [ChatRequest] = []
    var failure = false
    var answer = "Respuesta"
    var pauseGeneration = false
    var generationGate: CheckedContinuation<Void, Never>?
    func load() async throws {}
    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String {
        requests.append(request)
        onPartial("Partial")
        if pauseGeneration { await withCheckedContinuation { generationGate = $0 } }
        onPartial("Updated partial")
        if failure { throw LocalModelError.unavailable }
        return answer
    }
}

@MainActor
private final class DownloadableModelStub: DownloadableChatModel {
    var installed = false
    var initialError: LocalModelError?
    var installs = 0
    var gate: CheckedContinuation<Void, Never>?
    func load() async throws {
        if !installed, let initialError { throw initialError }
        if !installed { throw LocalModelError.notDownloaded }
    }
    func install(status: @escaping @MainActor (String) -> Void) async throws {
        installs += 1
        status("Descargando modelo: 50%")
        await withCheckedContinuation { gate = $0 }
        installed = true
    }
    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String {
        "Respuesta"
    }
}

@Test @MainActor func invalidDownloadedModelOffersVerifiedRedownload() async {
    let model = DownloadableModelStub()
    model.initialError = .invalidDownloadedResources
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.language = .english
    await chat.start()
    #expect(chat.needsModelDownload)
    #expect(chat.errorMessage == "The downloaded model failed verification. Download it again.")
    let install = Task { await chat.installModel() }
    while model.gate == nil { await Task.yield() }
    model.gate?.resume()
    await install.value
    #expect(chat.isModelReady)
    #expect(!chat.needsModelDownload)
}

@Test @MainActor func downloadedChatModelStartsOnceAndEnablesConversation() async {
    let model = DownloadableModelStub()
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    await chat.start()
    #expect(chat.needsModelDownload)
    #expect(!chat.isModelReady)
    let first = Task { await chat.installModel() }
    while model.gate == nil { await Task.yield() }
    #expect(chat.isModelLoading)
    #expect(chat.status == "Descargando modelo: 50%")
    let second = Task { await chat.installModel() }
    await second.value
    #expect(model.installs == 1)
    model.gate?.resume()
    await first.value
    #expect(chat.isModelReady)
    #expect(!chat.needsModelDownload)
    #expect(!chat.isModelLoading)
}

@MainActor
private final class OutputStub: SpeechOutput {
    func stop() {}
    func speakReply(_ text: String, languageCode: String) -> Bool { true }
}

@MainActor
private final class DownloadableOutputStub: DownloadableVoiceOutput {
    var isVoiceModelReady = false
    var installs = 0
    var installError: Error?
    var gate: CheckedContinuation<Void, Never>?
    func prepareInstalled() async { }
    func installVoiceModel(progress: @escaping @MainActor (VoiceModelPreparationUpdate) -> Void) async throws {
        installs += 1
        progress(.downloading(0.5))
        await withCheckedContinuation { gate = $0 }
        if let installError { throw installError }
        progress(.verifying)
        progress(.preparing)
        isVoiceModelReady = true
    }
    func isAvailable(languageCode: String) -> Bool { true }
    func stop() { }
    func speakReply(_ text: String, languageCode: String) -> Bool { true }
    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool { true }
}

private enum VoiceInstallStubError: Error, ConversationErrorDescription {
    case failed
    func description(for language: ConversationLanguage) -> String {
        language == .spanish ? "Falta un archivo." : "A file is missing."
    }
}

@Test @MainActor func kokoroInstallIsSingleAndLocalized() async {
    let output = DownloadableOutputStub()
    let chat = ChatController(model: ModelStub(), speechInput: InputStub(), speechOutput: output)
    chat.language = .english
    let first = Task { await chat.installVoiceModel() }
    while output.gate == nil { await Task.yield() }
    #expect(chat.voiceModelStatus == "Downloading Kokoro: 50%")
    chat.language = .spanish
    #expect(chat.voiceModelStatus == "Descargando Kokoro: 50%")
    chat.language = .english
    let second = Task { await chat.installVoiceModel() }
    await second.value
    #expect(output.installs == 1)
    output.gate?.resume()
    await first.value
    #expect(!chat.isVoiceModelInstalling)
    #expect(chat.isVoiceModelReady)
    #expect(chat.voiceModelStatus == "Kokoro ready for offline use.")
    chat.language = .spanish
    #expect(chat.voiceModelStatus == "Kokoro listo para usar sin conexión.")
}

@Test @MainActor func kokoroInstallFailureRelocalizes() async {
    let output = DownloadableOutputStub()
    output.installError = VoiceInstallStubError.failed
    let chat = ChatController(model: ModelStub(), speechInput: InputStub(), speechOutput: output)
    chat.language = .english
    let install = Task { await chat.installVoiceModel() }
    while output.gate == nil { await Task.yield() }
    output.gate?.resume()
    await install.value
    #expect(!chat.isVoiceModelReady)
    #expect(chat.voiceModelStatus == "Couldn't install Kokoro: A file is missing.")
    chat.language = .spanish
    #expect(chat.voiceModelStatus == "No se pudo instalar Kokoro: Falta un archivo.")
}

@MainActor
private final class SessionStub: SpeechSession {
    let updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error>
    let continuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    var cancelled = false
    var finishes = 0
    var pauseCancel = false
    var cancelGate: CheckedContinuation<Void, Never>?
    var pauseFinish = false
    var finishGate: CheckedContinuation<Void, Never>?
    init() {
        let pair = AsyncThrowingStream<SpeechRecognitionUpdate, Error>.makeStream()
        updates = pair.stream
        continuation = pair.continuation
    }
    func finish() async {
        finishes += 1
        if pauseFinish { await withCheckedContinuation { finishGate = $0 } }
        continuation.finish()
    }
    func cancel() async {
        if pauseCancel { await withCheckedContinuation { cancelGate = $0 } }
        cancelled = true
        continuation.finish()
    }
}

@MainActor
private final class InputStub: SpeechInput {
    var starts = 0
    var gate: CheckedContinuation<Void, Never>?
    var failure = false
    var startupError: SpeechServiceError?
    let session = SessionStub()
    func start(language: SpeechInputLanguage, installMissingAssets: Bool,
               onAssetProgress: (@Sendable (Double) -> Void)?) async throws -> any SpeechSession {
        starts += 1
        await withCheckedContinuation { gate = $0 }
        if failure { throw SpeechServiceError.audioInputUnavailable }
        if let startupError { throw startupError }
        return session
    }
}

@Test @MainActor func sendsLatestMessageOnceAndKeepsOnlySuccessfulExchanges() async {
    let model = ModelStub()
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "Hola"
    await chat.send()
    chat.draft = "Necesito consejos"
    await chat.send()
    #expect(model.requests[0].history.isEmpty)
    #expect(model.requests[1].history == [CompletedExchange(user: "Hola", assistant: "Respuesta")])
    #expect(model.requests[1].latestMessage == "Necesito consejos")
    model.failure = true
    chat.draft = "failed question"
    await chat.send()
    model.failure = false
    chat.draft = "follow-up"
    await chat.send()
    #expect(model.requests.last?.history.count == 2)
    #expect(model.requests.last?.history.contains(where: { $0.user == "failed question" }) == false)
    #expect(chat.messages[5].isComplete == false)
    #expect(chat.messages.last?.isComplete == true)
}

@Test @MainActor func emptyReplyIsNotAddedToHistory() async {
    let model = ModelStub()
    model.answer = "  "
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "Hello"
    await chat.send()
    #expect(chat.errorMessage != nil)
    #expect(chat.messages.last?.isComplete == false)
    model.answer = "Hi"
    chat.draft = "Again"
    await chat.send()
    #expect(model.requests.last?.history.isEmpty == true)
}

@Test @MainActor func duplicateTapsAreIgnoredDuringStartupAndSendingIsDisabled() async {
    let input = InputStub()
    let model = ModelStub()
    let chat = ChatController(model: model, speechInput: input, speechOutput: OutputStub())
    let first = Task { await chat.toggleRecording() }
    while input.gate == nil { await Task.yield() }
    #expect(chat.recordingState == .preparing)
    await chat.toggleRecording()
    chat.draft = "keep this draft"
    await chat.send()
    #expect(input.starts == 1)
    #expect(model.requests.isEmpty)
    input.gate?.resume()
    await first.value
    #expect(chat.recordingState == .recording)
    await chat.toggleRecording()
    #expect(chat.recordingState == .idle)
    #expect(input.session.finishes == 1)
}

@Test @MainActor func failedStartReturnsToIdleAndAllowsTyping() async {
    let input = InputStub()
    input.failure = true
    let chat = ChatController(model: ModelStub(), speechInput: input, speechOutput: OutputStub())
    let task = Task { await chat.toggleRecording() }
    while input.gate == nil { await Task.yield() }
    input.gate?.resume()
    await task.value
    #expect(chat.recordingState == .idle)
    #expect(chat.errorMessage != nil)
    #expect(chat.canSend)
}

@Test @MainActor func backgroundingDuringStartupCancelsLateSession() async {
    let input = InputStub()
    let chat = ChatController(model: ModelStub(), speechInput: input, speechOutput: OutputStub())
    let first = Task { await chat.toggleRecording() }
    while input.gate == nil { await Task.yield() }
    let cancel = Task { await chat.cancelRecording() }
    while chat.recordingState != .stopping { await Task.yield() }
    input.gate?.resume()
    await first.value
    await cancel.value
    #expect(input.session.cancelled)
    #expect(chat.recordingState == .idle)
}

#if canImport(AVFAudio)
import AVFAudio

private final class BufferSinkStub: AudioBufferSink, Sendable {
    let received: @Sendable (Bool) -> Void
    init(received: @escaping @Sendable (Bool) -> Void) { self.received = received }
    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime?) {
        received(Thread.isMainThread)
    }
}

// Simulates AVFAudio retaining a non-Sendable Objective-C block and invoking it
// on its own queue. This must not inherit the test's main-actor executor check.
private struct SystemTapInvocation: @unchecked Sendable {
    let callback: AVAudioNodeTapBlock
    func invoke() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16)!
        callback(buffer, AVAudioTime(sampleTime: 0, atRate: 48000))
    }
}

@Test @MainActor func audioTapRunsOnFrameworkQueueWithoutMainActorAssertion() async {
    let ranOnMain = await withCheckedContinuation { continuation in
        let sink = BufferSinkStub { continuation.resume(returning: $0) }
        let invocation = SystemTapInvocation(callback: AudioTapCallback.make(for: sink))
        DispatchQueue.global().async { invocation.invoke() }
    }
    #expect(!ranOnMain)
}
#endif

@Test @MainActor func streamingUpdatesFollowMessageIDAndDuplicateSendIsIgnored() async {
    let model = ModelStub()
    model.pauseGeneration = true
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "question"
    let send = Task { await chat.send() }
    while model.generationGate == nil { await Task.yield() }
    let replyID = chat.messages.last!.id
    chat.messages.reverse()
    chat.draft = "next question"
    await chat.send()
    #expect(model.requests.count == 1)
    model.generationGate?.resume()
    await send.value
    #expect(chat.messages.first(where: { $0.id == replyID })?.text == "Respuesta")
    #expect(chat.messages.first(where: { $0.role == .user })?.text == "question")
    #expect(chat.draft == "next question")
}

@Test @MainActor func duplicateTapsAndSendAreIgnoredWhileStopping() async {
    let input = InputStub()
    input.session.pauseFinish = true
    let chat = ChatController(model: ModelStub(), speechInput: input, speechOutput: OutputStub())
    let start = Task { await chat.toggleRecording() }
    while input.gate == nil { await Task.yield() }
    input.gate?.resume()
    await start.value
    let stop = Task { await chat.toggleRecording() }
    while input.session.finishGate == nil { await Task.yield() }
    await chat.toggleRecording()
    chat.draft = "still editable"
    await chat.send()
    #expect(input.starts == 1)
    #expect(input.session.finishes == 1)
    #expect(chat.messages.isEmpty)
    input.session.finishGate?.resume()
    await stop.value
    #expect(chat.recordingState == .idle)
    #expect(chat.draft == "still editable")
}

@Test @MainActor func permissionDenialAndMissingAssetsKeepTypedFallback() async {
    for error in [SpeechServiceError.microphonePermissionDenied, .speechAssetsNotInstalled("es-AR")] {
        let input = InputStub()
        input.startupError = error
        let chat = ChatController(model: ModelStub(), speechInput: input, speechOutput: OutputStub())
        let start = Task { await chat.toggleRecording() }
        while input.gate == nil { await Task.yield() }
        input.gate?.resume()
        await start.value
        #expect(chat.recordingState == .idle)
        #expect(chat.errorMessage != nil || chat.needsSpeechAssets)
        chat.draft = "typed fallback"
        await chat.send()
        #expect(chat.messages.last?.isComplete == true)
    }
}

@Test @MainActor func resetRejectsLateGenerationAndClearsHistory() async {
    let model = ModelStub()
    model.pauseGeneration = true
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "first"
    let send = Task { await chat.send() }
    while model.generationGate == nil { await Task.yield() }
    await chat.newConversation()
    model.generationGate?.resume()
    await send.value
    #expect(chat.messages.isEmpty)
    #expect(chat.draft.isEmpty)
    #expect(!chat.isGenerating)
    model.pauseGeneration = false
    chat.draft = "second"
    await chat.send()
    #expect(model.requests.last?.history.isEmpty == true)
}

@Test @MainActor func stopRejectsLateGenerationUpdates() async {
    let model = ModelStub()
    model.pauseGeneration = true
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "first"
    let send = Task { await chat.send() }
    while model.generationGate == nil { await Task.yield() }
    chat.stopGeneration()
    let stoppedText = chat.messages.last?.text
    model.generationGate?.resume()
    await send.value
    #expect(chat.messages.last?.text == stoppedText)
    #expect(!chat.isGenerating)
}

@Test func voiceTurnIsSubmittedOnceAfterCaptureFinishes() {
    var voice = VoiceConversationMachine()
    guard case .startCapture(let capture) = voice.begin().first else { Issue.record("missing capture"); return }
    _ = voice.captureStarted(capture)
    voice.recognized("Hola", isFinal: true, operation: capture)
    #expect(voice.state == .listening)
    #expect(voice.finishTurn(operation: capture) == [.finishCapture(capture)])
    #expect(voice.finishTurn(operation: capture).isEmpty)
    guard case .generate(let text, let generation) = voice.captureFinished(capture).first else { Issue.record("missing generation"); return }
    #expect(text == "Hola")
    #expect(voice.captureFinished(capture).isEmpty)
    guard case .speak(_, let playback) = voice.generated("Hola", operation: generation).first else { Issue.record("missing playback"); return }
    #expect(voice.playbackFinished(playback).count == 1)
    #expect(voice.playbackFinished(playback).isEmpty)
}

@Test func voiceMuteEndAndInterruptRejectStaleCallbacks() {
    var voice = VoiceConversationMachine()
    guard case .startCapture(let capture) = voice.begin().first else { Issue.record("missing capture"); return }
    _ = voice.captureStarted(capture)
    voice.recognized("hello", isFinal: true, operation: capture)
    _ = voice.finishTurn(operation: capture)
    guard case .generate(_, let generation) = voice.captureFinished(capture).first else { Issue.record("missing generation"); return }
    _ = voice.setMuted(true)
    guard case .speak(_, let playback) = voice.generated("hello", operation: generation).first else { Issue.record("missing playback"); return }
    #expect(voice.playbackFinished(playback).isEmpty)
    #expect(voice.state == .muted)
    guard case .startCapture(let next) = voice.setMuted(false).first else { Issue.record("missing restart"); return }
    _ = voice.interruptSession()
    #expect(voice.captureStarted(next).isEmpty)
    #expect(voice.state == .interrupted)
    #expect(!voice.resume().isEmpty)
    _ = voice.end()
    #expect(voice.state == .ended)
    #expect(voice.playbackFinished(playback).isEmpty)
    #expect(voice.resume().isEmpty)
}

@Test func voiceMuteDuringFinalizationFinishesReplyThenStaysMuted() {
    var voice = VoiceConversationMachine()
    guard case .startCapture(let capture) = voice.begin().first else { Issue.record("missing capture"); return }
    _ = voice.captureStarted(capture)
    voice.recognized("question", isFinal: true, operation: capture)
    _ = voice.finishTurn(operation: capture)
    #expect(voice.setMuted(true).isEmpty)
    #expect(voice.state == .finishingTurn)
    guard case .generate(let text, let generation) = voice.captureFinished(capture).first else { Issue.record("missing generation"); return }
    #expect(text == "question")
    guard case .speak(_, let playback) = voice.generated("reply", operation: generation).first else { Issue.record("missing playback"); return }
    #expect(voice.playbackFinished(playback).isEmpty)
    #expect(voice.state == .muted)
    #expect(voice.setMuted(false).count == 1)
    #expect(voice.state == .preparing)
}

@Test func voiceEmptyTurnAndStartupFailure() {
    var voice = VoiceConversationMachine()
    guard case .startCapture(let capture) = voice.begin().first else { Issue.record("missing capture"); return }
    _ = voice.captureStarted(capture)
    _ = voice.finishTurn(operation: capture)
    guard case .startCapture(let next) = voice.captureFinished(capture).first else { Issue.record("missing restart"); return }
    #expect(!voice.fail(operation: next).isEmpty)
    #expect(voice.state == .failed)
    #expect(voice.captureStarted(next).isEmpty)
    #expect(!voice.begin().isEmpty)
}

@Test func voiceTurnRequiresAudioTranscriptAndSustainedSilence() {
    var detector = VoiceTurnDetector()
    detector.observeTranscript("hello")
    #expect(!detector.shouldFinish(at: 10))
    detector.observe(level: 0.1, at: 10)
    #expect(!detector.shouldFinish(at: 11.1))
    detector.observe(level: 0.1, at: 11)
    #expect(!detector.shouldFinish(at: 12))
    #expect(detector.shouldFinish(at: 12.3))
    detector.observeTranscript(" ")
    #expect(!detector.shouldFinish(at: 20))
}

@Test func voicePlaybackInterruptionAndStaleGeneration() {
    var voice = VoiceConversationMachine()
    guard case .startCapture(let capture) = voice.begin().first else { Issue.record("missing capture"); return }
    _ = voice.captureStarted(capture)
    voice.recognized("hello", isFinal: true, operation: capture)
    _ = voice.finishTurn(operation: capture)
    guard case .generate(_, let generation) = voice.captureFinished(capture).first else { Issue.record("missing generation"); return }
    guard case .speak(_, let playback) = voice.generated("reply", operation: generation).first else { Issue.record("missing playback"); return }
    let effects = voice.interruptPlayback()
    #expect(effects.first == .stopSpeaking)
    #expect(effects.count == 2)
    #expect(voice.playbackFinished(playback).isEmpty)
    #expect(voice.generated("late", operation: generation).isEmpty)
}

@MainActor private final class VoiceOutputStub: VoiceSpeechOutput {
    var completion: (@MainActor (SpeechPlaybackResult) -> Void)?
    var spoken: [String] = []
    var available = true
    func isAvailable(languageCode: String) -> Bool { available }
    func stop() { let callback = completion; completion = nil; callback?(.cancelled) }
    func speakReply(_ text: String, languageCode: String) -> Bool { true }
    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool {
        spoken.append(text)
        self.completion = completion
        return true
    }
    func finish() { let callback = completion; completion = nil; callback?(.finished) }
    func fail() { let callback = completion; completion = nil; callback?(.failed) }
}

@MainActor private final class VoiceInputStub: SpeechInput {
    var sessions: [SessionStub] = []
    var startError: Error?
    func start(language: SpeechInputLanguage, installMissingAssets: Bool,
               onAssetProgress: (@Sendable (Double) -> Void)?) async throws -> any SpeechSession {
        if let startError { throw startError }
        let session = SessionStub()
        sessions.append(session)
        return session
    }
}

@Test @MainActor func coordinatorSubmitsOnceAfterCaptureAndRestartsAfterPlayback() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    var submitted: [String] = []
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { text in submitted.append(text); return "Reply" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty { await Task.yield() }
    let session = input.sessions[0]
    while voice.state != .listening { await Task.yield() }
    session.continuation.yield(.transcript(text: "Hello", isFinal: true))
    while voice.transcript != "Hello" { await Task.yield() }
    #expect(submitted.isEmpty)
    #expect(voice.recoverableTranscript == "Hello")
    voice.finishTurn()
    voice.finishTurn()
    while voice.state != .speaking { await Task.yield() }
    #expect(session.finishes == 1)
    #expect(submitted == ["Hello"])
    #expect(voice.recoverableTranscript.isEmpty)
    #expect(output.spoken == ["Reply"])
    output.finish()
    while input.sessions.count < 2 || voice.state != .listening { await Task.yield() }
    #expect(voice.state == .listening)
    voice.end()
}

@Test @MainActor func coordinatorMutePreventsRestartAndEndRejectsPlaybackCompletion() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .spanishArgentina,
        generate: { _ in "Respuesta" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty { await Task.yield() }
    while voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Hola", isFinal: true))
    while voice.transcript != "Hola" { await Task.yield() }
    voice.finishTurn()
    while voice.state != .speaking { await Task.yield() }
    voice.setMuted(true)
    output.finish()
    #expect(voice.state == .muted)
    #expect(input.sessions.count == 1)
    voice.end()
    output.finish()
    #expect(voice.state == .ended)
}

@Test @MainActor func coordinatorMuteWhileFinishingPreservesAcceptedTurn() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    var submitted: [String] = []
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { text in submitted.append(text); return "Reply" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    let session = input.sessions[0]
    session.pauseFinish = true
    session.continuation.yield(.transcript(text: "Keep this turn", isFinal: true))
    while voice.transcript != "Keep this turn" { await Task.yield() }
    voice.finishTurn()
    while session.finishGate == nil { await Task.yield() }
    voice.setMuted(true)
    #expect(voice.state == .finishingTurn)
    #expect(!session.cancelled)
    session.finishGate?.resume()
    while voice.state != .speaking { await Task.yield() }
    #expect(submitted == ["Keep this turn"])
    output.finish()
    #expect(voice.state == .muted)
    #expect(input.sessions.count == 1)
    voice.end()
}

@Test @MainActor func coordinatorPlaybackFailureStopsHandsFreeLoop() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in "Reply" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Question", isFinal: true))
    while voice.transcript != "Question" { await Task.yield() }
    voice.finishTurn()
    while voice.state != .speaking { await Task.yield() }
    output.fail()
    #expect(voice.state == .failed)
    #expect(voice.errorMessage != nil)
    #expect(input.sessions.count == 1)
    voice.end()
}

@Test @MainActor func coordinatorStartupFailureCanBeRetried() async {
    let input = VoiceInputStub()
    input.startError = SpeechServiceError.microphonePermissionDenied
    let voice = VoiceConversationCoordinator(input: input, output: VoiceOutputStub(), language: .spanishArgentina,
        generate: { _ in nil }, cancelGeneration: {})
    voice.start()
    while voice.state == .preparing { await Task.yield() }
    #expect(voice.state == .failed)
    #expect(voice.errorMessage != nil)
    #expect(!voice.needsSpeechAssets)
    input.startError = nil
    voice.start()
    while voice.state == .preparing { await Task.yield() }
    #expect(voice.state == .listening)
    voice.end()
}

@Test @MainActor func coordinatorOffersAssetInstallationOnlyForMissingAssets() async {
    let input = VoiceInputStub()
    input.startError = SpeechServiceError.speechAssetsNotInstalled("en-US")
    let voice = VoiceConversationCoordinator(input: input, output: VoiceOutputStub(), language: .englishUnitedStates,
        generate: { _ in nil }, cancelGeneration: {})
    voice.start()
    while voice.state == .preparing { await Task.yield() }
    #expect(voice.state == .failed)
    #expect(voice.needsSpeechAssets)
    input.startError = nil
    voice.start(installMissingAssets: true)
    while voice.state == .preparing { await Task.yield() }
    #expect(voice.state == .listening)
    #expect(!voice.needsSpeechAssets)
    voice.end()
}

@Test @MainActor func coordinatorBackgroundRequiresExplicitResume() async {
    let input = VoiceInputStub()
    let voice = VoiceConversationCoordinator(input: input, output: VoiceOutputStub(), language: .englishUnitedStates,
        generate: { _ in "Reply" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    let first = input.sessions[0]
    voice.interruptSession()
    #expect(voice.state == .interrupted)
    first.continuation.yield(.transcript(text: "stale", isFinal: true))
    for _ in 0..<5 { await Task.yield() }
    #expect(voice.state == .interrupted)
    #expect(voice.transcript.isEmpty)
    #expect(input.sessions.count == 1)
    voice.resume()
    while input.sessions.count < 2 || voice.state != .listening { await Task.yield() }
    #expect(first.cancelled)
    voice.end()
}

@Test @MainActor func coordinatorInterruptedPlaybackRejectsOldCompletion() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .spanishArgentina,
        generate: { _ in "Respuesta" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Hola", isFinal: true))
    while voice.transcript != "Hola" { await Task.yield() }
    voice.finishTurn()
    while voice.state != .speaking { await Task.yield() }
    let stale = output.completion
    voice.interruptPlayback()
    while input.sessions.count < 2 || voice.state != .listening { await Task.yield() }
    stale?(.finished)
    #expect(voice.state == .listening)
    #expect(input.sessions.count == 2)
    voice.end()
}

@MainActor private final class VoiceGenerationGate {
    var continuation: CheckedContinuation<String?, Never>?
    func generate() async -> String? {
        await withCheckedContinuation { continuation = $0 }
    }
}

@Test @MainActor func coordinatorWaitsForCancelledGenerationBeforeCapturingAgain() async {
    let input = VoiceInputStub()
    let gate = VoiceGenerationGate()
    let voice = VoiceConversationCoordinator(input: input, output: VoiceOutputStub(), language: .englishUnitedStates,
        generate: { _ in await gate.generate() }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Hello", isFinal: true))
    while voice.transcript != "Hello" { await Task.yield() }
    voice.finishTurn()
    while gate.continuation == nil { await Task.yield() }
    voice.interruptSession()
    voice.resume()
    for _ in 0..<10 { await Task.yield() }
    #expect(input.sessions.count == 1)
    gate.continuation?.resume(returning: "stale reply")
    while input.sessions.count < 2 || voice.state != .listening { await Task.yield() }
    #expect(voice.state == .listening)
    voice.end()
}

@Test @MainActor func coordinatorDoesNotCaptureWithoutInstalledVoice() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    output.available = false
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in "Reply" }, cancelGeneration: {})
    voice.start()
    #expect(voice.state == .failed)
    #expect(voice.errorMessage != nil)
    #expect(input.sessions.isEmpty)
    voice.end()
}

@Test @MainActor func coordinatorIgnoresDuplicateStartDuringActiveSession() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in "Reply" }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    output.available = false
    voice.start(installMissingAssets: true)
    #expect(voice.state == .listening)
    #expect(voice.errorMessage == nil)
    #expect(input.sessions.count == 1)
    voice.end()
}

@Test @MainActor func coordinatorEndDuringStartupCancelsLateSession() async {
    let input = InputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in "Reply" }, cancelGeneration: {})
    voice.start()
    while input.gate == nil { await Task.yield() }
    voice.end()
    input.gate?.resume()
    while !input.session.cancelled { await Task.yield() }
    #expect(voice.state == .ended)
    #expect(output.spoken.isEmpty)
}

@Test @MainActor func coordinatorEndDuringGenerationRejectsLateReply() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let gate = VoiceGenerationGate()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in await gate.generate() }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Hello", isFinal: true))
    while voice.transcript != "Hello" { await Task.yield() }
    voice.finishTurn()
    while gate.continuation == nil { await Task.yield() }
    #expect(voice.recoverableTranscript.isEmpty)
    let recovered = voice.endAndRecoverTranscript()
    #expect(recovered == "Hello")
    #expect(voice.recoverableTranscript == "Hello")
    gate.continuation?.resume(returning: "late reply")
    for _ in 0..<10 { await Task.yield() }
    #expect(voice.state == .ended)
    #expect(output.spoken.isEmpty)
    #expect(input.sessions.count == 1)
}

@Test @MainActor func coordinatorInterruptedGenerationRetainsTranscript() async {
    let input = VoiceInputStub()
    let gate = VoiceGenerationGate()
    let voice = VoiceConversationCoordinator(input: input, output: VoiceOutputStub(), language: .englishUnitedStates,
        generate: { _ in await gate.generate() }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Keep this question", isFinal: true))
    while voice.transcript != "Keep this question" { await Task.yield() }
    voice.finishTurn()
    while gate.continuation == nil { await Task.yield() }
    voice.interruptSession()
    #expect(voice.recoverableTranscript == "Keep this question")
    gate.continuation?.resume(returning: "late reply")
    for _ in 0..<10 { await Task.yield() }
    #expect(voice.state == .interrupted)
    voice.end()
}

@Test @MainActor func coordinatorEmptyGeneratedReplyFailsAndRetainsTranscript() async {
    let input = VoiceInputStub()
    let output = VoiceOutputStub()
    let voice = VoiceConversationCoordinator(input: input, output: output, language: .englishUnitedStates,
        generate: { _ in "  " }, cancelGeneration: {})
    voice.start()
    while input.sessions.isEmpty || voice.state != .listening { await Task.yield() }
    input.sessions[0].continuation.yield(.transcript(text: "Question", isFinal: true))
    while voice.transcript != "Question" { await Task.yield() }
    voice.finishTurn()
    while voice.state != .failed { await Task.yield() }
    #expect(voice.recoverableTranscript == "Question")
    #expect(voice.errorMessage != nil)
    #expect(output.spoken.isEmpty)
    voice.end()
}

@Test @MainActor func submittedVoiceTurnPreservesTypedDraftAndSharesHistory() async {
    let model = ModelStub()
    let chat = ChatController(model: model, speechInput: InputStub(), speechOutput: OutputStub())
    chat.draft = "unfinished typed thought"
    #expect(await chat.submit("spoken question") == "Respuesta")
    #expect(chat.draft == "unfinished typed thought")
    #expect(chat.messages.first?.text == "spoken question")
    chat.draft = "typed follow-up"
    await chat.send()
    #expect(model.requests.last?.history == [CompletedExchange(user: "spoken question", assistant: "Respuesta")])
    #expect(model.requests.last?.latestMessage == "typed follow-up")
}

@Test func qwen35BudgetRemovesWholeTurnsBeforeNotesAndKeepsLatestQuestion() throws {
    let old = Qwen35Exchange(user: String(repeating: "a", count: 2200), assistant: String(repeating: "b", count: 2200))
    let recent = Qwen35Exchange(user: "recent", assistant: "reply")
    var receivedQuestion = ""
    let result = try Qwen35ContextBudget.fit(instructions: "system", note: "approved note", history: [old, recent], question: "latest") { system, history, latest in
        receivedQuestion = latest
        return system.utf8.count + history.reduce(0) { $0 + $1.user.utf8.count + $1.assistant.utf8.count } + latest.utf8.count + 100
    }
    #expect(receivedQuestion == "latest")
    #expect(result.history == [recent])
    #expect(result.removedExchanges == 1)
    #expect(!result.noteShortened)
    #expect(result.tokenCount <= Qwen35ContextBudget.inputLimit)
}

@Test func qwen35DiagnosticUsesTheChatSystemPrompt() throws {
    for (instructions, heading) in [
        (CompanionPrompt.spanish, CompanionPrompt.spanishNotesHeading),
        (CompanionPrompt.english, CompanionPrompt.englishNotesHeading),
    ] {
        let note = "Prefiero tomar té."
        let budget = try Qwen35ContextBudget.fit(instructions: instructions, note: note, history: [],
                                                  question: "¿Qué prefiero?", noteHeading: heading) {
            system, _, latest in system.utf8.count + latest.utf8.count
        }
        var request = ChatRequest(instructions: instructions,
                                  approvedNotes: [ApprovedNote(name: "Perfil.md", text: note)],
                                  history: [], latestMessage: "¿Qué prefiero?")
        request.notesHeading = heading
        #expect(budget.system == request.sessionInstructions)
    }
}

@Test func qwen35BudgetReducesNotesOnlyAfterHistoryAndRejectsOversizedQuestion() throws {
    let old = Qwen35Exchange(user: "old", assistant: "reply")
    let count: (String, [Qwen35Exchange], String) -> Int = { system, history, question in
        system.utf8.count + history.reduce(0) { $0 + $1.user.utf8.count + $1.assistant.utf8.count } + question.utf8.count + 100
    }
    let result = try Qwen35ContextBudget.fit(instructions: "system", note: String(repeating: "ñ", count: 4000), history: [old], question: "latest", count: count)
    #expect(result.history.isEmpty)
    #expect(result.noteShortened)
    #expect(result.tokenCount <= Qwen35ContextBudget.inputLimit)
    #expect(throws: Qwen35BudgetError.self) {
        try Qwen35ContextBudget.fit(instructions: "system", note: "", history: [], question: String(repeating: "😀", count: 1000), count: count)
    }
}

@Test @MainActor func concurrentRecordingCancellationsWaitForCleanup() async {
    let input = InputStub()
    let chat = ChatController(model: ModelStub(), speechInput: input, speechOutput: OutputStub())
    let start = Task { await chat.toggleRecording() }
    while input.gate == nil { await Task.yield() }
    input.gate?.resume()
    await start.value
    input.session.pauseCancel = true
    let first = Task { await chat.cancelRecording() }
    while input.session.cancelGate == nil { await Task.yield() }
    var secondFinished = false
    let second = Task { await chat.cancelRecording(); secondFinished = true }
    for _ in 0..<10 { await Task.yield() }
    #expect(!secondFinished)
    input.session.pauseCancel = false
    input.session.cancelGate?.resume()
    await first.value
    await second.value
    #expect(input.session.cancelled)
    #expect(chat.recordingState == .idle)
}
