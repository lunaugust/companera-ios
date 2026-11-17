import SwiftUI
import UniformTypeIdentifiers

struct MemoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearance") private var appearance = ChatAppearance.dark.rawValue
    @Bindable var chat: ChatController
    @State private var importing = false
    @State private var exporting = false
    @State private var importPreview: MarkdownImportPreview?
    @State private var exportPreview: MarkdownExportPreview?

    private let notes = MarkdownNotesService()
    private func tr(_ spanish: String, _ english: String) -> String {
        chat.language == .spanish ? spanish : english
    }
    private func describe(_ error: Error) -> String {
        if let error = error as? MarkdownNotesError { return error.description(for: chat.language) }
        if let error = error as? MemoryStoreError { return error.description(for: chat.language) }
        return error.localizedDescription
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Propuesta de recuerdo", "Memory proposal")) {
                    Picker(tr("Nota", "Note"), selection: $chat.selectedMemoryNote) {
                        ForEach(MemoryNote.allCases) { note in Text(note.rawValue).tag(note) }
                    }
                    TextField(tr("Editá el recuerdo antes de guardarlo", "Edit the memory before saving"), text: $chat.memoryDraft, axis: .vertical)
                        .lineLimit(3...8)
                    Button(tr("Aprobar y guardar", "Approve and save")) { Task { await chat.saveApprovedMemory() } }
                        .disabled(chat.memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section(tr("Notas locales", "Local notes")) {
                    ForEach(MemoryNote.allCases) { note in
                        NavigationLink(note.rawValue) {
                            ScrollView {
                                Text(verbatim: chat.memory[note].isEmpty ? tr("Nota vacía", "Empty note") : chat.memory[note])
                                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                            }
                            .navigationTitle(note.rawValue)
                        }
                    }
                }
                Section {
                    Button(tr("Importar tres notas…", "Import three notes…")) { importing = true }
                    Button(tr("Exportar a una carpeta…", "Export to a folder…")) { exporting = true }
                } header: {
                    Text("Markdown")
                } footer: {
                    Text(tr("Solo Perfil.md, Intereses.md y Objetivos.md. Revisá cada cambio antes de confirmarlo.", "Only Perfil.md, Intereses.md and Objetivos.md. Review each change before confirming."))
                }
                if let importPreview {
                    previewSection(tr("Vista previa de importación", "Import preview"), changes: importPreview.changes) {
                        guard let store = chat.store else { return }
                        Task {
                            do {
                                try await notes.commitImport(importPreview, into: store)
                                try await chat.refreshMemory()
                                self.importPreview = nil
                            } catch { chat.errorMessage = describe(error) }
                        }
                    }
                }
                if let exportPreview {
                    previewSection(tr("Vista previa de exportación", "Export preview"), changes: exportPreview.notes) {
                        do {
                            try notes.commitExport(exportPreview)
                            self.exportPreview = nil
                        } catch { chat.errorMessage = describe(error) }
                    }
                }
            }
            .navigationTitle(tr("Memoria", "Memory"))
            .toolbar { Button(tr("Cerrar", "Close")) { dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText], allowsMultipleSelection: true) { result in
                do { importPreview = try notes.previewImport(from: result.get(), replacing: chat.memory) }
                catch { chat.errorMessage = describe(error) }
            }
            .fileImporter(isPresented: $exporting, allowedContentTypes: [.folder]) { result in
                do { exportPreview = try notes.previewExport(chat.memory, to: result.get()) }
                catch { chat.errorMessage = describe(error) }
            }
            .alert(tr("Memoria", "Memory"), isPresented: Binding(
                get: { chat.errorMessage != nil },
                set: { if !$0 { chat.errorMessage = nil } }
            )) {
                Button(tr("Entendido", "OK")) { chat.errorMessage = nil }
            } message: {
                Text(verbatim: chat.errorMessage ?? "")
            }
        }
        .tint(ChatPalette(scheme: ChatAppearance(rawValue: appearance)?.scheme ?? colorScheme).accent)
        .preferredColorScheme(ChatAppearance(rawValue: appearance)?.scheme)
    }

    private func previewSection(_ title: String, changes: [MarkdownNoteChange], confirm: @escaping () -> Void) -> some View {
        Section(title) {
            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: 5) {
                    Text(change.note.rawValue).bold()
                    Text(change.isNewFile ? tr("Archivo nuevo", "New file") : change.hasChanges ? tr("Se reemplazará", "Will be replaced") : tr("Sin cambios", "No changes"))
                        .foregroundStyle(.secondary)
                    Text(verbatim: String(change.replacementContent.prefix(400))).font(.caption).lineLimit(6)
                }
            }
            Button(tr("Confirmar los tres archivos", "Confirm all three files"), action: confirm)
        }
    }
}
