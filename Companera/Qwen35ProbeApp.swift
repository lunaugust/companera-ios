import Darwin
import CryptoKit
import Foundation
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import SwiftUI
import Tokenizers

@main struct Qwen35ProbeApp: App {
    var body: some Scene { WindowGroup { Qwen35ProbeView() } }
}

/// Diagnostic only: this does not replace the shipping model.
private struct Qwen35ProbeView: View {
    @State private var model: ModelContainer?
    @State private var session: ChatSession?
    @State private var status = "Preparando modelo experimental…"
    @State private var prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?"
    @State private var response = ""
    @State private var notes = "Prefiero tomar té."
    @State private var templateResult = "Sin verificar"
    @State private var contextResult = ""
    @State private var verificationSeconds: Double?
    @State private var loadSeconds: Double?
    @State private var readySeconds: Double?
    @State private var firstTextSeconds: Double?
    @State private var outputTokens: Int?
    @State private var tokensPerSecond: Double?
    @State private var peakMiB: Double?
    @State private var generation: Task<Void, Never>?
    @State private var installing = false
    @State private var loading = false
    @State private var history: [Qwen35Exchange] = []
    @State private var sessionContext: String?
    @State private var isSpanish = true
    private var instructions: String { isSpanish ? CompanionPrompt.spanish : CompanionPrompt.english }
    private var buildID: String {
        Bundle.main.object(forInfoDictionaryKey: "CompaneraBuildCommit") as? String ?? "local-unidentified"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Qwen3.5 2B 8-bit · prueba experimental").font(.title2.bold())
                Text("Versión: \(buildID)").font(.caption).textSelection(.enabled)
                Text("El modelo (2,02 GB) se descarga desde una versión fijada y se verifica antes de usarlo. La descarga necesita espacio temporal adicional.").foregroundStyle(.secondary)
                Text(status)
                if model == nil {
                    Button(installing ? "Descargando y verificando…" : loading ? "Cargando modelo…" : "Descargar modelo") {
                        Task { await installModel() }
                    }
                    .disabled(installing || loading)
                    .buttonStyle(.borderedProminent)
                }
                Text("Plantilla: \(templateResult)").font(.caption)
                if !contextResult.isEmpty { Text(contextResult).font(.caption) }
                if let verificationSeconds { Text(String(format: "Verificación local: %.2f s", verificationSeconds)) }
                if let loadSeconds { Text(String(format: "Carga MLX: %.2f s", loadSeconds)) }
                if let readySeconds { Text(String(format: "Tiempo hasta listo: %.2f s", readySeconds)) }
                if let firstTextSeconds { Text(String(format: "Primer texto: %.2f s", firstTextSeconds)) }
                if let outputTokens, let tokensPerSecond { Text(String(format: "%d tokens · %.1f tokens/s", outputTokens, tokensPerSecond)) }
                if let peakMiB { Text(String(format: "Pico de memoria: %.0f MiB", peakMiB)) }
                Text("Estado térmico: \(thermalLabel)")
                HStack {
                    Button("Español") {
                        isSpanish = true; prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?"
                        resetConversation()
                    }.disabled(generation != nil)
                    Button("English") {
                        isSpanish = false; prompt = "Hi. Can we talk in English about a difficult day?"
                        resetConversation()
                    }.disabled(generation != nil)
                    Button("Reiniciar") { resetConversation() }.disabled(generation != nil)
                }.buttonStyle(.bordered)
                TextField("Nota de referencia para la prueba", text: $notes, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .disabled(generation != nil)
                    .onChange(of: notes) { _, _ in resetConversation() }
                TextField("Mensaje de prueba", text: $prompt, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder).disabled(generation != nil)
                HStack {
                    Button("Enviar") { generation = Task { await generate() } }
                        .disabled(model == nil || generation != nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Detener") { generation?.cancel() }.disabled(generation == nil)
                }.buttonStyle(.borderedProminent)
                ForEach(history) { entry in
                    Text("Vos: \(entry.user)\nCompañera: \(entry.assistant)").textSelection(.enabled)
                }
                Text(response).textSelection(.enabled)
            }.padding(20)
        }.task { await load() }
    }

    private var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "normal"
        case .fair: "moderado"
        case .serious: "alto"
        case .critical: "crítico"
        @unknown default: "desconocido"
        }
    }

    private func resetConversation() {
        session = nil
        sessionContext = nil
        history = []
        response = ""
    }

    @MainActor private func load() async {
        guard !installing, !loading, model == nil else { return }
        loading = true
        defer { loading = false }
        let readyStart = Date()
        verificationSeconds = nil
        loadSeconds = nil
        readySeconds = nil
        let verificationStart = Date()
        var modelLoadStart: Date?
        do {
            status = "Verificando modelo guardado…"
            guard let url = try await Qwen35ModelStore.verifiedInstalledURL() else {
                verificationSeconds = Date().timeIntervalSince(verificationStart)
                status = "Descargá el modelo con conexión. Después podés probarlo en modo avión."
                return
            }
            verificationSeconds = Date().timeIntervalSince(verificationStart)
            let loadStart = Date()
            modelLoadStart = loadStart
            let loaded = try await LLMModelFactory.shared.loadContainer(from: url, using: #huggingFaceTokenizerLoader())
            loadSeconds = Date().timeIntervalSince(loadStart)
            let tokenizer = await loaded.tokenizer
            let sentinel = "COMPANERA_PROMPT_SENTINEL"
            let tokens = try tokenizer.applyChatTemplate(messages: [
                ["role": "system", "content": instructions],
                ["role": "user", "content": sentinel]
            ], tools: nil, additionalContext: ["enable_thinking": false])
            let rendered = tokenizer.decode(tokenIds: tokens, skipSpecialTokens: false)
            let once = rendered.components(separatedBy: sentinel).count == 2
            let nonThinking = rendered.hasSuffix("<|im_start|>assistant\n<think>\n\n</think>\n\n")
                && !rendered.contains("/nothink")
            guard once && nonThinking && tokens.count < 3584 else {
                templateResult = "FALLÓ: revisar plantilla y tokenizador"; status = "Plantilla no validada; generación deshabilitada."; return
            }
            templateResult = "Sin razonamiento; pregunta única; \(tokens.count) tokens"
            model = loaded
            readySeconds = Date().timeIntervalSince(readyStart)
            peakMiB = peakMemory()
            status = "Modelo experimental listo. Probá también en modo avión."
        } catch {
            if verificationSeconds == nil { verificationSeconds = Date().timeIntervalSince(verificationStart) }
            if let modelLoadStart, loadSeconds == nil { loadSeconds = Date().timeIntervalSince(modelLoadStart) }
            peakMiB = peakMemory()
            status = "No se pudo cargar o validar: \(error.localizedDescription)"
        }
    }

    @MainActor private func installModel() async {
        guard !installing, !loading else { return }
        installing = true
        defer { installing = false }
        do {
            _ = try await Qwen35ModelStore.install { stage in status = stage }
            await loadInstalledModel()
        } catch {
            status = "Descarga o verificación falló: \(error.localizedDescription). Reintentá con conexión."
        }
    }

    @MainActor private func loadInstalledModel() async {
        // Keep the install guard separate from the model-loading guard.
        installing = false
        await load()
    }

    @MainActor private func generate() async {
        guard let model else { generation = nil; return }
        let question = prompt
        let tokenizer = await model.tokenizer
        let budget: Qwen35BudgetedContext
        do {
            budget = try Qwen35ContextBudget.fit(instructions: instructions, note: notes, history: history,
                                                 question: question,
                                                 noteHeading: isSpanish ? CompanionPrompt.spanishNotesHeading : CompanionPrompt.englishNotesHeading) { system, exchanges, latest in
                var messages: [[String: any Sendable]] = [["role": "system", "content": system]]
                for exchange in exchanges {
                    messages.append(["role": "user", "content": exchange.user])
                    messages.append(["role": "assistant", "content": exchange.assistant])
                }
                messages.append(["role": "user", "content": latest])
                return try tokenizer.applyChatTemplate(messages: messages, tools: nil,
                    additionalContext: ["enable_thinking": false]).count
            }
        } catch Qwen35BudgetError.questionTooLong {
            status = "Mensaje demasiado largo para el presupuesto de contexto."
            generation = nil
            return
        } catch {
            status = "No se pudo contar el contexto: \(error.localizedDescription)"
            generation = nil
            return
        }
        contextResult = "Contexto: \(budget.tokenCount)/3584 tokens · \(budget.removedExchanges) turnos antiguos excluidos" + (budget.noteShortened ? " · nota reducida" : "")
        if budget.removedExchanges > 0 || budget.system != sessionContext { session = nil }
        history = budget.history
        let context = budget.system
        let retained = budget.history
        var restored: [Chat.Message] = [.system(context)]
        for exchange in retained {
            restored.append(.user(exchange.user))
            restored.append(.assistant(exchange.assistant))
        }
        let current = session ?? ChatSession(model, history: restored,
            generateParameters: GenerateParameters(maxTokens: 512), additionalContext: ["enable_thinking": false])
        session = current
        sessionContext = context
        response = ""
        firstTextSeconds = nil
        outputTokens = nil
        tokensPerSecond = nil
        let start = Date()
        status = "Generando…"
        do {
            for try await event in current.streamDetails(to: question) {
                try Task.checkCancellation()
                if let chunk = event.chunk {
                    if firstTextSeconds == nil && !chunk.isEmpty { firstTextSeconds = Date().timeIntervalSince(start) }
                    response += chunk
                }
                if let info = event.info { outputTokens = info.generationTokenCount; tokensPerSecond = info.tokensPerSecond }
            }
            try Task.checkCancellation()
            guard !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                session = nil
                response = ""
                status = "El modelo no produjo una respuesta."
                generation = nil
                return
            }
            guard !["<think>", "</think>", "<|im_start|>", "<|im_end|>"].contains(where: { response.contains($0) }) else {
                session = nil
                response = ""
                status = "La respuesta incluyó marcas internas; no se agregó a la conversación."
                generation = nil
                return
            }
            history.append(Qwen35Exchange(user: question, assistant: response))
            response = ""
            status = "Respuesta terminada. Verificá calidad, idioma y memoria."
        } catch {
            // Discard any partially-mutated session after cancellation or failure.
            session = nil
            status = "Generación interrumpida: \(error.localizedDescription)"
        }
        peakMiB = peakMemory()
        generation = nil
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
