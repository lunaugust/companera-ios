import SwiftUI

@main struct Qwen35DownloadCheckApp: App {
    var body: some Scene { WindowGroup { Qwen35DownloadCheckView() } }
}

/// A download-only iPhone check while the MLX diagnostic requires Metal tools.
/// It uses the same pinned, checksummed store as the inference diagnostic.
private struct Qwen35DownloadCheckView: View {
    @State private var status = "Verificando si el modelo ya está descargado…"
    @State private var installed = false
    @State private var busy = false
    @State private var elapsedSeconds: Double?
    @State private var verificationSeconds: Double?
    @State private var freeStorageBytes: Int64?

    private var buildID: String {
        Bundle.main.object(forInfoDictionaryKey: "CompaneraBuildCommit") as? String ?? "local-unidentified"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Qwen3.5 · comprobación de descarga").font(.title2.bold())
                Text("Esta app de prueba descarga 2.020.105.267 bytes después de instalarse. Verifica seis archivos por tamaño y SHA-256. No incluye el modelo ni genera respuestas.")
                    .foregroundStyle(.secondary)
                Text("Versión: \(buildID)").font(.caption).textSelection(.enabled)
                Text(status).font(.body).textSelection(.enabled)
                if let elapsedSeconds {
                    Text(String(format: "Descarga y verificación: %.1f s", elapsedSeconds))
                }
                if let verificationSeconds {
                    Text(String(format: "Última verificación local: %.1f s", verificationSeconds))
                }
                if let freeStorageBytes {
                    Text(String(format: "Espacio libre estimado: %.2f GiB (%lld bytes)",
                                Double(freeStorageBytes) / 1_073_741_824, freeStorageBytes))
                }
                Button(busy ? "Trabajando…" : installed ? "Verificar de nuevo" : "Descargar y verificar") {
                    Task {
                        if installed { await verifyInstalled() }
                        else { await install() }
                    }
                }
                .disabled(busy)
                .buttonStyle(.borderedProminent)
                Text(installed
                     ? "Listo para modo avión. Cerrá y volvé a abrir la app sin conexión: debe indicar que el modelo sigue verificado."
                     : "Usá Wi-Fi y dejá espacio libre adicional para la descarga temporal. Si se interrumpe, tocá de nuevo para reintentar.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 500, alignment: .leading)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .task { await verifyInstalled() }
    }

    @MainActor private func verifyInstalled() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        status = "Verificando archivos guardados…"
        let started = Date()
        do {
            installed = try await Qwen35ModelStore.verifiedInstalledURL() != nil
            status = installed ? "Modelo completo y verificado en este iPhone." : "Todavía no hay un modelo instalado."
        } catch {
            installed = false
            status = "Los archivos guardados no pasaron la verificación: \(error.localizedDescription)"
        }
        verificationSeconds = Date().timeIntervalSince(started)
        refreshStorage()
    }

    @MainActor private func install() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        elapsedSeconds = nil
        verificationSeconds = nil
        let start = Date()
        do {
            _ = try await Qwen35ModelStore.install { stage in status = stage }
            elapsedSeconds = Date().timeIntervalSince(start)
            installed = true
            status = "Modelo completo y verificado en este iPhone."
        } catch {
            installed = false
            status = "Descarga o verificación falló: \(error.localizedDescription). Reintentá con conexión."
        }
        refreshStorage()
    }

    @MainActor private func refreshStorage() {
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        freeStorageBytes = (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }
}
