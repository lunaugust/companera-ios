import Foundation
import Observation

enum ConversationLanguage: String, CaseIterable, Identifiable {
    case spanish
    case english

    var id: String { rawValue }
    var label: String { self == .spanish ? "Español (Argentina)" : "English" }
    var shortLabel: String { self == .spanish ? "ES" : "EN" }
    var speechLanguage: SpeechInputLanguage { self == .spanish ? .spanishArgentina : .englishUnitedStates }
}

protocol ConversationErrorDescription {
    func description(for language: ConversationLanguage) -> String
}

private enum VoiceModelState {
    case idle, downloading(Int), verifying, preparing, ready
    case failed(spanish: String, english: String)
}

struct ChatMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var isComplete = false
}

@MainActor @Observable
final class ChatController {
    var messages: [ChatMessage] = []
    var language: ConversationLanguage = .spanish
    var draft = ""
    var status = "Preparando modelo local…"
    private(set) var isModelReady = false
    private(set) var isModelLoading = true
    private(set) var needsModelDownload = false
    var errorMessage: String?
    var isGenerating = false
    private(set) var recordingState: RecordingState = .idle
    var isRecording: Bool { recordingState == .recording }
    var canSend: Bool { !isGenerating && recordingState == .idle }
    var canToggleRecording: Bool { !isGenerating && (recordingState == .idle || recordingState == .recording) }
    var speechProgress: Double?
    var needsSpeechAssets = false
    var speakReplies = false
    private var voiceModelState: VoiceModelState = .idle
    var voiceModelStatus: String {
        switch voiceModelState {
        case .idle: ""
        case .downloading(let percent): language == .spanish ? "Descargando Kokoro: \(percent)%" : "Downloading Kokoro: \(percent)%"
        case .verifying: language == .spanish ? "Verificando Kokoro…" : "Verifying Kokoro…"
        case .preparing: language == .spanish ? "Preparando voz Kokoro…" : "Preparing Kokoro voice…"
        case .ready: language == .spanish ? "Kokoro listo para usar sin conexión." : "Kokoro ready for offline use."
        case .failed(let spanish, let english): language == .spanish ? "No se pudo instalar Kokoro: \(spanish)" : "Couldn't install Kokoro: \(english)"
        }
    }
    private(set) var isVoiceModelInstalling = false
    private(set) var isVoiceModelReady = false
    var canInstallVoiceModel: Bool { speech is any DownloadableVoiceOutput }
    var memory = MemorySnapshot()
    var selectedMemoryNote: MemoryNote = .profile
    var memoryDraft = ""

    private let model: any ChatModel
    var modelDiagnostics: String {
        (model as? any DiagnosticChatModel)?.diagnostics(for: language) ?? ""
    }
    private let speechInput: any SpeechInput
    private let speech: any SpeechOutput
    private var completedHistory: [CompletedExchange] = []
    private var recordingID: UUID?
    private var startupTask: Task<any SpeechSession, Error>?
    private var generationTask: Task<String, Error>?
    private var generationID: UUID?
    private var generationOwnerID: UUID?
    private var startInProgress = false

    init(model: any ChatModel, speechInput: any SpeechInput, speechOutput: any SpeechOutput) {
        self.model = model
        self.speechInput = speechInput
        self.speech = speechOutput
    }
    private var memoryStore: LocalMemoryStore?
    private var recording: (any SpeechSession)?
    private var recordingTask: Task<Void, Never>?
    private var recordingCancellationTask: Task<Void, Never>?

    private func describe(_ error: Error) -> String { describe(error, for: language) }

    private func describe(_ error: Error, for language: ConversationLanguage) -> String {
        if let modelError = error as? LocalModelError { return modelError.description(for: language) }
        if let memoryError = error as? MemoryStoreError { return memoryError.description(for: language) }
        if let speechError = error as? SpeechServiceError { return speechError.description(for: language.speechLanguage) }
        if let localizedError = error as? any ConversationErrorDescription { return localizedError.description(for: language) }
        return error.localizedDescription
    }

    func start() async {
        guard !startInProgress else { return }
        startInProgress = true
        isModelLoading = true
        isModelReady = false
        needsModelDownload = false
        status = "Abriendo memoria local…"
        defer { isModelLoading = false; startInProgress = false }
        do {
            memoryStore = try LocalMemoryStore.makeDefault()
            try await refreshMemory()
        } catch { errorMessage = describe(error) }
        status = "Cargando modelo local…"
        do {
            try await model.load()
            status = "Modelo local listo"
            isModelReady = true
            prepareInstalledVoiceModel()
        } catch {
            status = "No se pudo cargar el modelo"
            let modelError = error as? LocalModelError
            needsModelDownload = modelError == .notDownloaded || modelError == .invalidDownloadedResources
            errorMessage = describe(error)
        }
    }

    func installModel() async {
        guard !isModelLoading, let downloadable = model as? any DownloadableChatModel else { return }
        isModelLoading = true
        needsModelDownload = false
        defer { isModelLoading = false }
        do {
            try await downloadable.install { [weak self] stage in self?.status = stage }
            isModelReady = true
            status = "Modelo local listo"
            prepareInstalledVoiceModel()
        } catch {
            status = "No se pudo cargar el modelo"
            needsModelDownload = true
            errorMessage = describe(error)
        }
    }

    private func prepareInstalledVoiceModel() {
        guard let output = speech as? any DownloadableVoiceOutput else { return }
        Task {
            await output.prepareInstalled()
            isVoiceModelReady = output.isVoiceModelReady
            if isVoiceModelReady { voiceModelState = .ready }
        }
    }

    func installVoiceModel() async {
        guard !isVoiceModelInstalling, let output = speech as? any DownloadableVoiceOutput else { return }
        isVoiceModelInstalling = true
        voiceModelState = .downloading(0)
        defer { isVoiceModelInstalling = false }
        do {
            try await output.installVoiceModel { [weak self] update in
                guard let self else { return }
                switch update {
                case .downloading(let fraction):
                    let percent = Int(min(100, max(0, fraction * 100)))
                    voiceModelState = .downloading(percent)
                case .verifying:
                    voiceModelState = .verifying
                case .preparing:
                    voiceModelState = .preparing
                }
            }
            isVoiceModelReady = output.isVoiceModelReady
            voiceModelState = isVoiceModelReady ? .ready : .failed(
                spanish: "El modelo de voz todavía no está listo.",
                english: "The voice model is not ready yet.")
        } catch {
            voiceModelState = .failed(spanish: describe(error, for: .spanish),
                                      english: describe(error, for: .english))
        }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, canSend else { return }
        do { _ = try makeRequest(latestMessage: text).budgeted() }
        catch { errorMessage = describe(error); return }
        draft = ""
        await submit(text, readReply: speakReplies)
    }

    @discardableResult
    func submit(_ text: String, readReply: Bool = false) async -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, canSend else { return nil }
        let request: ChatRequest
        do { request = try makeRequest(latestMessage: text).budgeted() }
        catch { errorMessage = describe(error); return nil }
        let replyLanguage = language
        messages.append(ChatMessage(role: .user, text: text, isComplete: true))
        let answer = ChatMessage(role: .assistant, text: "")
        messages.append(answer)
        isGenerating = true
        let id = UUID()
        generationID = id
        generationOwnerID = id
        defer {
            if generationOwnerID == id {
                generationID = nil
                generationOwnerID = nil
                generationTask = nil
                isGenerating = false
            }
        }
        status = "Respondiendo en el iPhone…"
        do {
            let task = Task {
                try await model.generate(request) { [weak self] partial in
                    guard self?.generationID == id else { return }
                    self?.updateMessage(answer.id, text: partial)
                }
            }
            generationTask = task
            let result = try await task.value
            guard generationID == id, !task.isCancelled else { return nil }
            guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LocalModelError.emptyResponse
            }
            updateMessage(answer.id, text: result, isComplete: true)
            completedHistory.append(CompletedExchange(user: text, assistant: result))
            status = "Modelo local listo"
            if readReply && !speech.speakReply(result, languageCode: replyLanguage.speechLanguage.rawValue) {
                errorMessage = language == .spanish ? "No hay una voz instalada para este idioma." : "No voice is installed for this language."
            }
            return result
        } catch {
            guard generationID == id else { return nil }
            updateMessage(answer.id, text: language == .spanish ? "No pude responder ahora. Probá de nuevo." : "I couldn't reply just now. Please try again.")
            status = "Error del modelo local"
            errorMessage = describe(error)
            return nil
        }
    }

    func readAloud(_ text: String) {
        speech.stop()
        if !speech.speakReply(text, languageCode: language.speechLanguage.rawValue) {
            errorMessage = language == .spanish ? "No hay una voz instalada para este idioma." : "No voice is installed for this language."
        }
    }

    func makeVoiceCoordinator() -> VoiceConversationCoordinator? {
        guard isModelReady, canSend, let output = speech as? any VoiceSpeechOutput else { return nil }
        return VoiceConversationCoordinator(input: speechInput, output: output, language: language.speechLanguage,
            generate: { [weak self] text in await self?.submit(text) },
            cancelGeneration: { [weak self] in self?.stopGeneration() })
    }

    func stopGeneration() {
        generationID = nil
        generationTask?.cancel()
        // Keep the generation slot occupied until the cancelled task exits.
        // A runtime may take time to observe cancellation.
        speech.stop()
        if let index = messages.indices.last, messages[index].role == .assistant, !messages[index].isComplete {
            if messages[index].text.isEmpty { messages.remove(at: index) }
        }
        status = isModelReady ? "Modelo local listo" : "Preparando modelo local…"
    }

    func newConversation() async {
        stopGeneration()
        await cancelRecording()
        messages.removeAll()
        completedHistory.removeAll()
        draft = ""
    }

    private func updateMessage(_ id: UUID, text: String, isComplete: Bool = false) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
        messages[index].isComplete = isComplete
    }

    private func makeRequest(latestMessage: String) -> ChatRequest {
        let instructions = language == .spanish ? CompanionPrompt.spanish : CompanionPrompt.english
        var request = ChatRequest(instructions: instructions, approvedNotes: MemoryNote.allCases.map {
            ApprovedNote(name: $0.rawValue, text: memory[$0])
        }, history: completedHistory, latestMessage: latestMessage)
        if language == .spanish {
            request.notesHeading = CompanionPrompt.spanishNotesHeading
        }
        return request
    }

    func toggleRecording(installMissingAssets: Bool = false) async {
        guard canToggleRecording else { return }
        if let recording {
            recordingState = .stopping
            let updatesTask = recordingTask
            await recording.finish()
            await updatesTask?.value
            return
        }
        recordingState = .preparing
        let id = UUID()
        recordingID = id
        speech.stop()
        speechProgress = nil
        let input = speechInput
        let speechLanguage = language.speechLanguage
        let task = Task { [self] in
            try await input.start(language: speechLanguage, installMissingAssets: installMissingAssets,
                                  onAssetProgress: Self.speechProgressHandler(self, recording: id))
        }
        startupTask = task
        do {
            let session = try await task.value
            guard recordingID == id, !task.isCancelled else {
                await session.cancel()
                return
            }
            startupTask = nil
            recording = session
            recordingState = .recording
            let prefix = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            recordingTask = Task { [weak self] in
                var transcript = TranscriptAccumulator()
                do {
                    for try await update in session.updates {
                        guard let self, self.recordingID == id else { break }
                        if case .transcript(let text, let isFinal) = update {
                            let result = transcript.append(text, isFinal: isFinal)
                            self.draft = [prefix, result].filter { !$0.isEmpty }.joined(separator: " ")
                        }
                    }
                } catch {
                    if self?.recordingID == id { self?.errorMessage = self?.describe(error) }
                }
                await session.cancel()
                guard self?.recordingID == id else { return }
                self?.recording = nil
                self?.recordingID = nil
                self?.recordingState = .idle
                self?.recordingTask = nil
            }
        } catch {
            guard recordingID == id else { return }
            if let error = error as? SpeechServiceError, case .speechAssetsNotInstalled = error {
                needsSpeechAssets = true
            } else if !(error is CancellationError) {
                errorMessage = (error as? SpeechServiceError)?.description(for: language.speechLanguage) ?? error.localizedDescription
            }
            startupTask = nil
            recordingID = nil
            recordingState = .idle
        }
    }

    nonisolated private static func speechProgressHandler(_ controller: ChatController,
                                                          recording id: UUID) -> @Sendable (Double) -> Void {
        { [weak controller] progress in
            Task { @MainActor in
                guard controller?.recordingID == id else { return }
                controller?.speechProgress = progress
            }
        }
    }

    func cancelRecording() async {
        if let recordingCancellationTask {
            await recordingCancellationTask.value
            return
        }
        guard recordingState != .idle else { return }
        if recordingState == .stopping {
            await recordingTask?.value
            return
        }
        recordingState = .stopping
        recordingID = nil
        startupTask?.cancel()
        let cleanup = Task {
            if let task = startupTask, let session = try? await task.value { await session.cancel() }
            startupTask = nil
            await recording?.cancel()
            recordingTask?.cancel()
            await recordingTask?.value
            recordingTask = nil
            recording = nil
            recordingState = .idle
        }
        recordingCancellationTask = cleanup
        await cleanup.value
        recordingCancellationTask = nil
    }

    func refreshMemory() async throws {
        guard let memoryStore else { return }
        memory = try await memoryStore.snapshot()
    }

    func saveApprovedMemory() async {
        guard let memoryStore else { return }
        do {
            try await memoryStore.approveAndAdd(MemoryProposal(note: selectedMemoryNote, content: memoryDraft))
            memoryDraft = ""
            try await refreshMemory()
        } catch { errorMessage = describe(error) }
    }

    var store: LocalMemoryStore? { memoryStore }
}
