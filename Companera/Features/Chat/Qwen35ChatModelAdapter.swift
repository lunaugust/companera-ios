import Darwin
import Foundation
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Experimental integrated model. The default app keeps Qwen2.5 until device acceptance.
@MainActor
final class Qwen35ChatModelAdapter: DownloadableChatModel, DiagnosticChatModel {
    private var model: ModelContainer?
    private var verificationSeconds: Double?
    private var loadSeconds: Double?
    private var readySeconds: Double?
    private var firstTextSeconds: Double?
    private var outputTokens: Int?
    private var tokensPerSecond: Double?
    private var peakMiB: Double?
    private var templatePassed = false

    func diagnostics(for language: ConversationLanguage) -> String {
        let es = language == .spanish
        var lines = [es ? "Plantilla: \(templatePassed ? "validada, sin razonamiento" : "sin validar")" :
            "Template: \(templatePassed ? "validated, no reasoning" : "not validated")"]
        if let verificationSeconds { lines.append(String(format: es ? "Verificación local: %.2f s" : "Local verification: %.2f s", verificationSeconds)) }
        if let loadSeconds { lines.append(String(format: es ? "Carga MLX: %.2f s" : "MLX load: %.2f s", loadSeconds)) }
        if let readySeconds { lines.append(String(format: es ? "Tiempo hasta listo: %.2f s" : "Time to ready: %.2f s", readySeconds)) }
        if let firstTextSeconds { lines.append(String(format: es ? "Primer texto: %.2f s" : "First text: %.2f s", firstTextSeconds)) }
        if let outputTokens, let tokensPerSecond { lines.append(String(format: "%d tokens · %.1f tokens/s", outputTokens, tokensPerSecond)) }
        if let peakMiB { lines.append(String(format: es ? "Pico de memoria: %.0f MiB" : "Peak memory: %.0f MiB", peakMiB)) }
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = es ? "normal" : "nominal"
        case .fair: thermal = es ? "moderado" : "fair"
        case .serious: thermal = es ? "alto" : "serious"
        case .critical: thermal = es ? "crítico" : "critical"
        @unknown default: thermal = es ? "desconocido" : "unknown"
        }
        lines.append((es ? "Estado térmico: " : "Thermal state: ") + thermal)
        return lines.joined(separator: "\n")
    }

    func install(status: @escaping @MainActor (String) -> Void) async throws {
        do {
            _ = try await Qwen35ModelStore.install(status: status)
        } catch {
            throw Qwen35InstallError(underlying: error)
        }
        try await load()
    }

    func load() async throws {
        guard model == nil else { return }
        let readyStart = Date()
        let verifyStart = Date()
        defer { peakMiB = peakMemory() }
        let installed: URL?
        do {
            installed = try await Qwen35ModelStore.verifiedInstalledURL()
        } catch {
            verificationSeconds = Date().timeIntervalSince(verifyStart)
            throw LocalModelError.invalidDownloadedResources
        }
        guard let url = installed else {
            verificationSeconds = Date().timeIntervalSince(verifyStart)
            throw LocalModelError.notDownloaded
        }
        verificationSeconds = Date().timeIntervalSince(verifyStart)
        let loadStart = Date()
        let loaded = try await LLMModelFactory.shared.loadContainer(from: url, using: #huggingFaceTokenizerLoader())
        loadSeconds = Date().timeIntervalSince(loadStart)
        let tokenizer = await loaded.tokenizer
        let marker = "COMPANERA_PROMPT_SENTINEL"
        let tokens = try tokenizer.applyChatTemplate(messages: [
            ["role": "system", "content": CompanionPrompt.spanish],
            ["role": "user", "content": marker]
        ], tools: nil, additionalContext: ["enable_thinking": false])
        let rendered = tokenizer.decode(tokenIds: tokens, skipSpecialTokens: false)
        guard rendered.components(separatedBy: marker).count == 2,
              rendered.hasSuffix("<|im_start|>assistant\n<think>\n\n</think>\n\n"),
              tokens.count < ChatRequest.inputTokenLimit else {
            throw Qwen35AdapterError.templateMismatch
        }
        templatePassed = true
        model = loaded
        readySeconds = Date().timeIntervalSince(readyStart)
    }

    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String {
        try await load()
        guard let model else { throw LocalModelError.unavailable }
        let tokenizer = await model.tokenizer
        var fitted = try request.budgeted()
        while true {
            let count = try tokenizer.applyChatTemplate(messages: messages(for: fitted), tools: nil,
                additionalContext: ["enable_thinking": false]).count
            if count <= ChatRequest.inputTokenLimit { break }
            if !fitted.history.isEmpty {
                fitted.history.removeFirst()
            } else if let index = fitted.approvedNotes.firstIndex(where: { !$0.text.isEmpty }) {
                fitted.approvedNotes[index].text = String(fitted.approvedNotes[index].text.prefix(fitted.approvedNotes[index].text.count / 2))
            } else {
                throw LocalModelError.questionTooLong
            }
        }
        var history: [Chat.Message] = [.system(fitted.sessionInstructions)]
        for exchange in fitted.history {
            history.append(.user(exchange.user))
            history.append(.assistant(exchange.assistant))
        }
        let session = ChatSession(model, history: history,
            generateParameters: GenerateParameters(maxTokens: ChatRequest.outputTokenLimit),
            additionalContext: ["enable_thinking": false])
        var answer = ""
        firstTextSeconds = nil
        outputTokens = nil
        tokensPerSecond = nil
        let generationStart = Date()
        defer { peakMiB = peakMemory() }
        let internalMarkers = ["<think>", "</think>", "<|im_start|>", "<|im_end|>"]
        for try await event in session.streamDetails(to: fitted.latestMessage) {
            try Task.checkCancellation()
            if let chunk = event.chunk {
                if firstTextSeconds == nil && !chunk.isEmpty {
                    firstTextSeconds = Date().timeIntervalSince(generationStart)
                }
                answer += chunk
                guard !internalMarkers.contains(where: { answer.contains($0) }) else {
                    throw Qwen35AdapterError.reasoningMarkup
                }
                if let trimmed = ReplyRepetitionGuard.trimmedLoop(in: answer) {
                    answer = trimmed
                    break
                }
                // Keep the last 16 characters buffered so a split internal
                // delimiter cannot reach chat before it is recognized.
                onPartial(String(answer.dropLast(min(16, answer.count))))
            }
            if let info = event.info {
                outputTokens = info.generationTokenCount
                tokensPerSecond = info.tokensPerSecond
            }
        }
        try Task.checkCancellation()
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LocalModelError.emptyResponse }
        guard !internalMarkers.contains(where: { answer.contains($0) }) else {
            throw Qwen35AdapterError.reasoningMarkup
        }
        onPartial(answer)
        return answer
    }

    private func messages(for request: ChatRequest) -> [[String: any Sendable]] {
        var result: [[String: any Sendable]] = [["role": "system", "content": request.sessionInstructions]]
        for exchange in request.history {
            result.append(["role": "user", "content": exchange.user])
            result.append(["role": "assistant", "content": exchange.assistant])
        }
        result.append(["role": "user", "content": request.latestMessage])
        return result
    }

    private func peakMemory() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return max(Double(info.phys_footprint), Double(info.ledger_phys_footprint_peak)) / 1_048_576
    }
}

private struct Qwen35InstallError: LocalizedError, ConversationErrorDescription {
    let underlying: Error
    func description(for language: ConversationLanguage) -> String {
        language == .spanish ? errorDescription ?? "Falló la descarga del modelo." :
            "The model download or verification failed. Check your connection and retry."
    }
    var errorDescription: String? { underlying.localizedDescription }
}

private enum Qwen35AdapterError: LocalizedError, ConversationErrorDescription {
    case templateMismatch, reasoningMarkup
    func description(for language: ConversationLanguage) -> String {
        guard language == .english else { return errorDescription ?? "Error de Qwen3.5." }
        return switch self {
        case .templateMismatch: "The Qwen3.5 chat template did not pass validation."
        case .reasoningMarkup: "The reply included internal markup and was not added to the conversation."
        }
    }
    var errorDescription: String? {
        switch self {
        case .templateMismatch: "La plantilla de Qwen3.5 no pasó la comprobación local."
        case .reasoningMarkup: "La respuesta incluyó marcas internas; no se agregó a la conversación."
        }
    }
}
