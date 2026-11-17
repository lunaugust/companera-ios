import Foundation
#if canImport(CoreAILanguageModels)
import CoreAILanguageModels
import FoundationModels
#endif

enum LocalModelError: LocalizedError {
    case unavailable, missingResources, notDownloaded, invalidDownloadedResources, questionTooLong, emptyResponse

    func description(for language: ConversationLanguage) -> String {
        guard language == .english else { return errorDescription ?? "Error del modelo local." }
        switch self {
        case .unavailable: return "The local model is only available in the app installed on iPhone."
        case .missingResources: return "The model resources were not found in the app."
        case .notDownloaded: return "Download the verified model to use it offline."
        case .invalidDownloadedResources: return "The downloaded model failed verification. Download it again."
        case .questionTooLong: return "This message is too long for the local model. Split it into shorter messages."
        case .emptyResponse: return "The model did not produce a reply. Try rephrasing your message."
        }
    }

    var errorDescription: String? {
        switch self {
        case .unavailable: "El modelo local solo está disponible en la app instalada en el iPhone."
        case .missingResources: "No se encontraron los recursos del modelo en la app."
        case .notDownloaded: "Descargá el modelo verificado para usarlo sin conexión."
        case .invalidDownloadedResources: "El modelo descargado no pasó la verificación. Descargalo de nuevo."
        case .questionTooLong: "El mensaje es demasiado largo para el modelo local. Dividilo en mensajes más cortos."
        case .emptyResponse: "El modelo no produjo una respuesta. Probá reformular tu mensaje."
        }
    }
}

struct CompletedExchange: Equatable, Sendable {
    let user: String
    let assistant: String
}

struct ApprovedNote: Equatable, Sendable {
    let name: String
    var text: String
}

/// Detect a long phrase repeated three times at the end of a streamed reply.
/// Short repeated words and two repetitions can be intentional, so leave them alone.
enum ReplyRepetitionGuard {
    static func trimmedLoop(in text: String) -> String? {
        let characters = Array(text)
        let maxPhraseLength = min(200, characters.count / 3)
        guard maxPhraseLength >= 24 else { return nil }
        for length in 24...maxPhraseLength {
            let end = characters.count
            let last = characters[(end - length)..<end]
            let previous = characters[(end - 2 * length)..<(end - length)]
            let first = characters[(end - 3 * length)..<(end - 2 * length)]
            if last.elementsEqual(previous) && previous.elementsEqual(first) {
                return String(characters[..<(end - 2 * length)]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }
}

/// Only completed exchanges enter history. The current question is sent once,
/// separately from the rehydrated transcript.
struct ChatRequest: Equatable, Sendable {
    let instructions: String
    var approvedNotes: [ApprovedNote]
    var history: [CompletedExchange]
    let latestMessage: String
    var notesHeading = CompanionPrompt.englishNotesHeading

    static let outputTokenLimit = 512
    static let inputTokenLimit = 4096 - outputTokenLimit

    var sessionInstructions: String {
        let notes = approvedNotes.filter { !$0.text.isEmpty }
        guard !notes.isEmpty else { return instructions }
        return instructions + "\n\n" + notesHeading + "\n" + notes.map {
            "\($0.name):\n\($0.text)"
        }.joined(separator: "\n")
    }

    /// Qwen uses byte-level BPE. UTF-8 bytes conservatively bound text tokens;
    /// reserve extra space for role delimiters and the assistant prefix. This
    /// avoids guessing tokens from character count (especially for emoji).
    var inputTokenUpperBound: Int {
        128 + sessionInstructions.utf8.count + latestMessage.utf8.count
            + history.reduce(0) { $0 + $1.user.utf8.count + $1.assistant.utf8.count + 32 }
    }

    func budgeted() throws -> ChatRequest {
        var result = self
        let required = ChatRequest(instructions: instructions, approvedNotes: [], history: [], latestMessage: latestMessage)
        guard required.inputTokenUpperBound <= Self.inputTokenLimit else { throw LocalModelError.questionTooLong }
        while result.inputTokenUpperBound > Self.inputTokenLimit, !result.history.isEmpty {
            result.history.removeFirst()
        }
        // Drop oldest note excerpts only after all complete exchanges are gone.
        for index in result.approvedNotes.indices {
            let excess = result.inputTokenUpperBound - Self.inputTokenLimit
            guard excess > 0 else { break }
            let allowedBytes = max(0, result.approvedNotes[index].text.utf8.count - excess)
            var excerpt = ""
            var bytes = 0
            for character in result.approvedNotes[index].text {
                let next = String(character)
                guard bytes + next.utf8.count <= allowedBytes else { break }
                excerpt.append(character)
                bytes += next.utf8.count
            }
            result.approvedNotes[index].text = excerpt
        }
        return result
    }
}

@MainActor
protocol ChatModel {
    func load() async throws
    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String
}

@MainActor
protocol DownloadableChatModel: ChatModel {
    func install(status: @escaping @MainActor (String) -> Void) async throws
}

@MainActor
protocol DiagnosticChatModel: ChatModel {
    func diagnostics(for language: ConversationLanguage) -> String
}

@MainActor
final class OnDeviceModelAdapter: ChatModel {
#if canImport(CoreAILanguageModels)
    private var model: CoreAILanguageModel?
#endif

    func load() async throws {
#if canImport(CoreAILanguageModels)
        guard model == nil else { return }
        guard let url = Bundle.main.url(
            forResource: "Companera-Qwen2.5-1.5B-Instruct", withExtension: nil, subdirectory: "ModelResources"
        ) else { throw LocalModelError.missingResources }
        model = try await CoreAILanguageModel(resourcesAt: url, mode: .eager)
#else
        throw LocalModelError.unavailable
#endif
    }

    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String {
        let request = try request.budgeted()
#if canImport(CoreAILanguageModels)
        try await load()
        guard let model else { throw LocalModelError.unavailable }
        let session = LanguageModelSession(model: model, transcript: Self.transcript(for: request))
        var answer = ""
        for try await partial in session.streamResponse(
            to: request.latestMessage,
            options: GenerationOptions(temperature: 0.7, maximumResponseTokens: ChatRequest.outputTokenLimit)
        ) {
            try Task.checkCancellation()
            if let trimmed = ReplyRepetitionGuard.trimmedLoop(in: partial.content) {
                answer = trimmed
                onPartial(answer)
                break
            }
            answer = partial.content
            onPartial(answer)
        }
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LocalModelError.emptyResponse }
        return answer
#else
        throw LocalModelError.unavailable
#endif
    }

#if canImport(CoreAILanguageModels)
    static func transcript(for request: ChatRequest) -> Transcript {
        func segment(_ text: String) -> Transcript.Segment {
            .text(Transcript.TextSegment(content: text))
        }
        var entries: [Transcript.Entry] = [
            .instructions(Transcript.Instructions(segments: [segment(request.sessionInstructions)], toolDefinitions: []))
        ]
        for exchange in request.history {
            entries.append(.prompt(Transcript.Prompt(segments: [segment(exchange.user)])))
            entries.append(.response(Transcript.Response(assetIDs: [], segments: [segment(exchange.assistant)])))
        }
        return Transcript(entries: entries)
    }
#endif
}
