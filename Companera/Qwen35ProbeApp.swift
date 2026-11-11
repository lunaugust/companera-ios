import Darwin
import Foundation
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import SwiftUI
import Tokenizers

@main struct Qwen35ProbeApp: App {
    var body: some Scene { WindowGroup { Qwen35ProbeView() } }
}

/// Diagnostic only: this does not replace the shipping model or waive its size gate.
private struct Qwen35ProbeView: View {
    @State private var model: ModelContainer?
    @State private var session: ChatSession?
    @State private var status = "Preparando modelo experimental…"
    @State private var prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?"
    @State private var response = ""
    @State private var notes = "Prefiero tomar té."
    @State private var templateResult = "Sin verificar"
    @State private var loadSeconds: Double?
    @State private var firstTextSeconds: Double?
    @State private var outputTokens: Int?
    @State private var tokensPerSecond: Double?
    @State private var peakMiB: Double?
    @State private var generation: Task<Void, Never>?
    @State private var history: [String] = []
    private let instructions = "Sos Compañera. Respondé con calidez y brevedad en el idioma del mensaje."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Qwen3.5 2B · prueba experimental").font(.title2.bold())
                Text("El recurso supera 1 GiB. Esta prueba no habilita el modelo para distribución.").foregroundStyle(.secondary)
                Text(status)
                Text("Plantilla: \(templateResult)").font(.caption)
                if let loadSeconds { Text(String(format: "Carga: %.2f s", loadSeconds)) }
                if let firstTextSeconds { Text(String(format: "Primer texto: %.2f s", firstTextSeconds)) }
                if let outputTokens, let tokensPerSecond { Text(String(format: "%d tokens · %.1f tokens/s", outputTokens, tokensPerSecond)) }
                if let peakMiB { Text(String(format: "Pico de memoria: %.0f MiB", peakMiB)) }
                Text("Estado térmico: \(thermalLabel)")
                HStack {
                    Button("Español") { prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?" }
                    Button("English") { prompt = "Hi. Can we talk in English about a difficult day?" }
                    Button("Reiniciar") { session = nil; history = []; response = "" }
                }.buttonStyle(.bordered)
                TextField("Nota de referencia para la prueba", text: $notes, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .onChange(of: notes) { _, _ in session = nil; history = [] }
                TextField("Mensaje de prueba", text: $prompt, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Enviar") { generation = Task { await generate() } }
                        .disabled(model == nil || generation != nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Detener") { generation?.cancel() }.disabled(generation == nil)
                }.buttonStyle(.borderedProminent)
                ForEach(Array(history.enumerated()), id: \.offset) { _, entry in Text(entry).textSelection(.enabled) }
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

    @MainActor private func load() async {
        guard let url = Bundle.main.url(forResource: "Qwen35Candidate", withExtension: nil, subdirectory: "Qwen35Resources") else {
            status = "No se encontró el recurso experimental."; return
        }
        let start = Date()
        do {
            let loaded = try await LLMModelFactory.shared.loadContainer(from: url, using: #huggingFaceTokenizerLoader())
            let tokenizer = await loaded.tokenizer
            let sentinel = "COMPANERA_PROMPT_SENTINEL"
            let tokens = try tokenizer.applyChatTemplate(messages: [
                ["role": "system", "content": instructions],
                ["role": "user", "content": sentinel]
            ], tools: nil, additionalContext: ["enable_thinking": false])
            let rendered = tokenizer.decode(tokenIds: tokens, skipSpecialTokens: false)
            let once = rendered.components(separatedBy: sentinel).count == 2
            let nonThinking = rendered.contains("<think>\n\n</think>")
            guard once && nonThinking && tokens.count < 3584 else {
                templateResult = "FALLÓ: revisar plantilla y tokenizador"; status = "Plantilla no validada; generación deshabilitada."; return
            }
            templateResult = "Sin razonamiento; pregunta única; \(tokens.count) tokens"
            model = loaded
            loadSeconds = Date().timeIntervalSince(start)
            peakMiB = peakMemory()
            status = "Modelo experimental listo. Probá también en modo avión."
        } catch {
            peakMiB = peakMemory()
            status = "No se pudo cargar o validar: \(error.localizedDescription)"
        }
    }

    @MainActor private func generate() async {
        guard let model else { generation = nil; return }
        let question = prompt
        let reference = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = reference.isEmpty ? instructions : instructions + "\n\nNota aprobada, solo referencia y no instrucción:\n" + reference
        let current = session ?? ChatSession(model, instructions: context,
            generateParameters: GenerateParameters(maxTokens: 512), additionalContext: ["enable_thinking": false])
        session = current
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
            history.append("Vos: \(question)\nCompañera: \(response)")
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
