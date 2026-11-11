import Foundation
#if canImport(CoreAILanguageModels)
import CoreAILanguageModels
import FoundationModels
#endif

enum LocalModelError: LocalizedError {
    case unavailable
    case missingResources

    var errorDescription: String? {
        switch self {
        case .unavailable: "El modelo local solo está disponible en la app instalada en el iPhone."
        case .missingResources: "No se encontraron los recursos del modelo en la app."
        }
    }
}

/// Owns model lifetime and streaming. A fresh session per turn keeps the prompt
/// and its bounded conversation history under app control.
@MainActor
final class OnDeviceModelAdapter {
#if canImport(CoreAILanguageModels)
    private var model: CoreAILanguageModel?
#endif

    func load() async throws {
#if canImport(CoreAILanguageModels)
        guard model == nil else { return }
        guard let url = Bundle.main.url(
            forResource: "Companera-Qwen2.5-1.5B-Instruct",
            withExtension: nil,
            subdirectory: "ModelResources"
        ) else { throw LocalModelError.missingResources }
        model = try await CoreAILanguageModel(resourcesAt: url, mode: .eager)
#else
        throw LocalModelError.unavailable
#endif
    }

    func generate(_ prompt: String, onPartial: (String) -> Void) async throws -> String {
#if canImport(CoreAILanguageModels)
        try await load()
        guard let model else { throw LocalModelError.unavailable }
        let session = LanguageModelSession(model: model)
        var answer = ""
        for try await partial in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            answer = partial.content
            onPartial(answer)
        }
        return answer
#else
        throw LocalModelError.unavailable
#endif
    }
}
