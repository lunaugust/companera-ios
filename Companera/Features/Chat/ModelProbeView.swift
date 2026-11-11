import CoreAILanguageModels
import Darwin
import FoundationModels
import SwiftUI

/// Temporary device-only screen for the T0 feasibility measurements.
struct ModelProbeView: View {
    @State private var model: CoreAILanguageModel?
    @State private var prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?"
    @State private var response = ""
    @State private var status = "Cargando modelo local…"
    @State private var loadSeconds: TimeInterval?
    @State private var firstTokenSeconds: TimeInterval?
    @State private var generatedTokens: Int?
    @State private var tokensPerSecond: Double?
    @State private var peakMemoryMiB: Double?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Prueba del modelo local")
                    .font(.title2.bold())
                Text(status)
                    .foregroundStyle(.secondary)

                if let loadSeconds {
                    Text(String(format: "Carga: %.2f s", loadSeconds))
                }
                if let firstTokenSeconds {
                    Text(String(format: "Primer texto: %.2f s", firstTokenSeconds))
                }
                if let generatedTokens, let tokensPerSecond {
                    Text(String(format: "%d tokens · %.1f tokens/s tras el primer texto", generatedTokens, tokensPerSecond))
                }
                if let peakMemoryMiB {
                    Text(String(format: "Pico de memoria del proceso: %.0f MiB", peakMemoryMiB))
                }

                HStack {
                    Button("Español") {
                        prompt = "Hola. ¿Podemos charlar en español rioplatense sobre mi día?"
                    }
                    Button("English") {
                        prompt = "Hi. Can we talk in English about a difficult day?"
                    }
                }
                .buttonStyle(.bordered)

                TextField("Mensaje de prueba", text: $prompt, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)

                Button(busy ? "Generando…" : "Enviar") {
                    Task { await generate() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || model == nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text(response.isEmpty ? "La respuesta aparecerá acá." : response)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        guard model == nil else { return }
        guard let url = Bundle.main.url(
            forResource: "Companera-Qwen2.5-1.5B-Instruct",
            withExtension: nil,
            subdirectory: "ModelResources"
        ) else {
            status = "No se encontraron los recursos del modelo en la app."
            return
        }

        let started = Date()
        do {
            model = try await CoreAILanguageModel(resourcesAt: url, mode: .eager)
            loadSeconds = Date().timeIntervalSince(started)
            peakMemoryMiB = readPeakMemoryMiB()
            status = "Modelo listo. Probá con modo avión para comprobar el uso sin conexión."
        } catch {
            peakMemoryMiB = readPeakMemoryMiB()
            status = "No se pudo cargar el modelo: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func generate() async {
        guard let model, !busy else { return }
        busy = true
        defer { busy = false }
        response = ""
        firstTokenSeconds = nil
        generatedTokens = nil
        tokensPerSecond = nil
        status = "Generando localmente…"

        let session = LanguageModelSession(model: model)
        let started = Date()
        do {
            for try await partial in session.streamResponse(to: prompt) {
                if firstTokenSeconds == nil, !partial.content.isEmpty {
                    firstTokenSeconds = Date().timeIntervalSince(started)
                }
                response = partial.content
            }
            let elapsed = Date().timeIntervalSince(started)
            let tokens = session.usage.output.totalTokenCount
            generatedTokens = tokens
            tokensPerSecond = Double(tokens) / max(0.001, elapsed - (firstTokenSeconds ?? 0))
            peakMemoryMiB = readPeakMemoryMiB()
            status = "Respuesta terminada."
        } catch {
            peakMemoryMiB = readPeakMemoryMiB()
            status = "No se pudo generar: \(error.localizedDescription)"
        }
    }

    private func readPeakMemoryMiB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { integers in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), integers, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let peakBytes = max(Double(info.phys_footprint), Double(info.ledger_phys_footprint_peak))
        return peakBytes / 1_048_576
    }
}
