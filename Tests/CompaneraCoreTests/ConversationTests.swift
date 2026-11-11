import Foundation
import Testing
@testable import CompaneraCore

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
private final class OutputStub: SpeechOutput {
    func stop() {}
    func speakReply(_ text: String, languageCode: String) -> Bool { true }
}

@MainActor
private final class SessionStub: SpeechSession {
    let updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error>
    let continuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    var cancelled = false
    var finishes = 0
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
    func cancel() async { cancelled = true; continuation.finish() }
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
