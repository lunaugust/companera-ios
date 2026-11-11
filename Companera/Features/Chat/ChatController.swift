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

struct ChatMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
}

@MainActor @Observable
final class ChatController {
    var messages: [ChatMessage] = []
    var language: ConversationLanguage = .spanish
    var draft = ""
    var status = "Preparando modelo local… La primera vez puede tardar unos 20 minutos. Mantené la app abierta."
    var errorMessage: String?
    var isGenerating = false
    var isRecording = false
    var speechProgress: Double?
    var needsSpeechAssets = false
    var speakReplies = false
    var memory = MemorySnapshot()
    var selectedMemoryNote: MemoryNote = .profile
    var memoryDraft = ""

    private let model = OnDeviceModelAdapter()
    private let speech = NativeSpeechSynthesisService()
    private var memoryStore: LocalMemoryStore?
    private var recording: SpeechRecognitionSession?
    private var recordingTask: Task<Void, Never>?

    func start() async {
        do {
            memoryStore = try LocalMemoryStore.makeDefault()
            try await refreshMemory()
        } catch { errorMessage = error.localizedDescription }
        do {
            try await model.load()
            status = "Modelo local listo"
        } catch {
            status = "No se pudo cargar el modelo"
            errorMessage = error.localizedDescription
        }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        messages.append(ChatMessage(role: .user, text: text))
        messages.append(ChatMessage(role: .assistant, text: ""))
        let answerIndex = messages.count - 1
        isGenerating = true
        status = "Respondiendo en el iPhone…"
        do {
            let prompt = makePrompt()
            let answer = try await model.generate(prompt) { [weak self] partial in
                guard let self, self.messages.indices.contains(answerIndex) else { return }
                self.messages[answerIndex].text = partial
            }
            messages[answerIndex].text = answer
            status = "Modelo local listo"
            if speakReplies {
                let spoken = speech.speak(answer, languageCode: language.speechLanguage.rawValue)
                if !spoken { errorMessage = "No hay una voz instalada para este idioma." }
            }
        } catch {
            messages[answerIndex].text = "No pude responder ahora. Probá de nuevo."
            status = "Error del modelo local"
            errorMessage = error.localizedDescription
        }
        isGenerating = false
    }

    private func makePrompt() -> String {
        let instruction = language == .spanish
            ? "Sos Compañera, una interlocutora cálida y concisa. Respondé en español rioplatense usando vos. Escuchá antes de aconsejar. No afirmes recordar algo que no figure abajo."
            : "You are Compañera, a warm and concise conversational companion. Listen before offering advice. Do not claim to remember anything absent from the notes below."
        var prompt = "Instrucciones: \(instruction)\n\nNotas aprobadas por la persona:\n"
        for note in MemoryNote.allCases {
            prompt += "\(note.rawValue):\n\(String(memory[note].prefix(1200)))\n"
        }
        prompt += "\nConversación reciente:\n"
        // The export has a 4096-token context. Bound both note and transcript
        // text so long sessions never grow without limit.
        for message in messages.suffix(8) where !message.text.isEmpty {
            let role = message.role == .user ? "Persona" : "Compañera"
            prompt += "\(role): \(String(message.text.prefix(500)))\n"
        }
        return String(prompt.suffix(8_000)) + "\nCompañera:"
    }

    func toggleRecording(installMissingAssets: Bool = false) async {
        if let recording {
            isRecording = false
            self.recording = nil
            await recording.finish()
            return
        }
        speech.stop()
        do {
            speechProgress = nil
            let language = language.speechLanguage
            let session = try await NativeSpeechRecognitionService.start(
                language: language,
                installMissingAssets: installMissingAssets
            ) { [weak self] progress in
                Task { @MainActor in self?.speechProgress = progress }
            }
            recording = session
            isRecording = true
            recordingTask = Task { [weak self] in
                do {
                    for try await update in session.updates {
                        guard let self else { return }
                        if case .transcript(let text, _) = update { self.draft = text }
                    }
                } catch { self?.errorMessage = error.localizedDescription }
                self?.isRecording = false
                self?.recording = nil
            }
        } catch SpeechServiceError.speechAssetsNotInstalled(_) {
            needsSpeechAssets = true
        } catch { errorMessage = error.localizedDescription }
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
        } catch { errorMessage = error.localizedDescription }
    }

    var store: LocalMemoryStore? { memoryStore }
}
