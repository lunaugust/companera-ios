import SwiftUI
import UniformTypeIdentifiers

struct MemoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var chat: ChatController
    @State private var importing = false
    @State private var exporting = false
    @State private var importPreview: MarkdownImportPreview?
    @State private var exportPreview: MarkdownExportPreview?

    private let notes = MarkdownNotesService()

    var body: some View {
        NavigationStack {
            Form {
                Section("Propuesta de recuerdo") {
                    Picker("Nota", selection: $chat.selectedMemoryNote) {
                        ForEach(MemoryNote.allCases) { note in Text(note.rawValue).tag(note) }
                    }
                    TextField("Editá el recuerdo antes de guardarlo", text: $chat.memoryDraft, axis: .vertical)
                        .lineLimit(3...8)
                    Button("Aprobar y guardar") { Task { await chat.saveApprovedMemory() } }
                        .disabled(chat.memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section("Notas locales") {
                    ForEach(MemoryNote.allCases) { note in
                        NavigationLink(note.rawValue) {
                            ScrollView {
                                Text(chat.memory[note].isEmpty ? "Nota vacía" : chat.memory[note])
                                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                            }
                            .navigationTitle(note.rawValue)
                        }
                    }
                }
                Section {
                    Button("Importar tres notas…") { importing = true }
                    Button("Exportar a una carpeta…") { exporting = true }
                } header: {
                    Text("Markdown")
                } footer: {
                    Text("Solo Perfil.md, Intereses.md y Objetivos.md. Revisá cada cambio antes de confirmarlo.")
                }
                if let importPreview {
                    previewSection("Vista previa de importación", changes: importPreview.changes) {
                        guard let store = chat.store else { return }
                        Task {
                            do {
                                try await notes.commitImport(importPreview, into: store)
                                try await chat.refreshMemory()
                                self.importPreview = nil
                            } catch { chat.errorMessage = error.localizedDescription }
                        }
                    }
                }
                if let exportPreview {
                    previewSection("Vista previa de exportación", changes: exportPreview.notes) {
                        do {
                            try notes.commitExport(exportPreview)
                            self.exportPreview = nil
                        } catch { chat.errorMessage = error.localizedDescription }
                    }
                }
            }
            .navigationTitle("Memoria")
            .toolbar { Button("Cerrar") { dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText], allowsMultipleSelection: true) { result in
                do { importPreview = try notes.previewImport(from: result.get(), replacing: chat.memory) }
                catch { chat.errorMessage = error.localizedDescription }
            }
            .fileImporter(isPresented: $exporting, allowedContentTypes: [.folder]) { result in
                do { exportPreview = try notes.previewExport(chat.memory, to: result.get()) }
                catch { chat.errorMessage = error.localizedDescription }
            }
            .alert("Memoria", isPresented: Binding(
                get: { chat.errorMessage != nil },
                set: { if !$0 { chat.errorMessage = nil } }
            )) {
                Button("Entendido") { chat.errorMessage = nil }
            } message: {
                Text(chat.errorMessage ?? "")
            }
        }
    }

    private func previewSection(_ title: String, changes: [MarkdownNoteChange], confirm: @escaping () -> Void) -> some View {
        Section(title) {
            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: 5) {
                    Text(change.note.rawValue).bold()
                    Text(change.isNewFile ? "Archivo nuevo" : change.hasChanges ? "Se reemplazará" : "Sin cambios")
                        .foregroundStyle(.secondary)
                    Text(String(change.replacementContent.prefix(400))).font(.caption).lineLimit(6)
                }
            }
            Button("Confirmar los tres archivos", action: confirm)
        }
    }
}
