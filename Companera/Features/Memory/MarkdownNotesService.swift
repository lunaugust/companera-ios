import Foundation

enum MarkdownNotesError: LocalizedError {
    case expectedExactlyThreeFiles
    case duplicateOrUnknownFilename(String)
    case notAFolder
    case unreadableUTF8(String)
    case noteTooLarge(String)
    case stalePreview
    case couldNotCoordinateFileAccess

    func description(for language: ConversationLanguage) -> String {
        guard language == .english else { return errorDescription ?? "Error de Markdown." }
        switch self {
        case .expectedExactlyThreeFiles: return "Select exactly Perfil.md, Intereses.md and Objetivos.md."
        case .duplicateOrUnknownFilename(let name): return "The file \(name) is duplicated or not in the allowed set."
        case .notAFolder: return "The selected location is not an accessible folder."
        case .unreadableUTF8(let name): return "Couldn't read \(name) as UTF-8 text."
        case .noteTooLarge(let name): return "\(name) exceeds the 2 MB limit."
        case .stalePreview: return "The files changed after the preview. Review them again before exporting."
        case .couldNotCoordinateFileAccess: return "Couldn't coordinate access to the files. Please try again."
        }
    }

    var errorDescription: String? {
        switch self {
        case .expectedExactlyThreeFiles:
            "Seleccioná exactamente Perfil.md, Intereses.md y Objetivos.md."
        case .duplicateOrUnknownFilename(let name):
            "El archivo \(name) no pertenece al conjunto de notas permitido o está repetido."
        case .notAFolder:
            "La ubicación elegida no es una carpeta accesible."
        case .unreadableUTF8(let name):
            "No se pudo leer \(name) como texto UTF-8."
        case .noteTooLarge(let name):
            "\(name) supera el límite de 2 MB."
        case .stalePreview:
            "Los archivos cambiaron desde la vista previa. Revisá los cambios antes de exportar."
        case .couldNotCoordinateFileAccess:
            "No se pudo coordinar el acceso a los archivos. Probá de nuevo."
        }
    }
}

struct MarkdownNoteChange: Identifiable, Equatable, Sendable {
    let note: MemoryNote
    let previousContent: String?
    let replacementContent: String

    var id: String { note.rawValue }
    var isNewFile: Bool { previousContent == nil }
    var hasChanges: Bool { previousContent != replacementContent }
}

struct MarkdownImportPreview: Sendable {
    fileprivate let current: MemorySnapshot
    fileprivate let replacement: MemorySnapshot

    var changes: [MarkdownNoteChange] {
        MemoryNote.allCases.map { note in
            MarkdownNoteChange(
                note: note,
                previousContent: current[note],
                replacementContent: replacement[note]
            )
        }
    }
}

struct MarkdownExportPreview: Sendable {
    fileprivate let folderURL: URL
    fileprivate let changes: [MarkdownNoteChange]

    var notes: [MarkdownNoteChange] { changes }
}

/// Import/export helpers for exactly the three legacy Obsidian notes.
/// Import and export are preview operations until the matching commit method is called.
@MainActor
struct MarkdownNotesService {
    private let fileManager: FileManager
    private let maximumNoteBytes = 2 * 1024 * 1024

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// Reads exactly the allowlisted files and prepares a replacement preview.
    /// `current` is captured from LocalMemoryStore before showing the preview.
    func previewImport(
        from selectedFiles: [URL],
        replacing current: MemorySnapshot
    ) throws -> MarkdownImportPreview {
        let imported = try readExactlyThreeFiles(selectedFiles)
        return MarkdownImportPreview(current: current, replacement: imported)
    }

    /// Commits a prior preview after explicit user confirmation.
    /// The local notes are not changed if they differ from the preview baseline.
    func commitImport(_ preview: MarkdownImportPreview, into store: LocalMemoryStore) async throws {
        try await store.replaceAll(with: preview.replacement, expecting: preview.current)
    }

    /// Prepares replacement of the three fixed filenames inside a user-selected folder.
    /// Missing destination notes are shown as new files; existing contents are captured for conflict checks.
    func previewExport(_ snapshot: MemorySnapshot, to folderURL: URL) throws -> MarkdownExportPreview {
        try withSecurityScope(folderURL) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: folderURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw MarkdownNotesError.notAFolder
            }

            let changes = try coordinate(folderURL, reading: true) { coordinatedFolder in
                try MemoryNote.allCases.map { note -> MarkdownNoteChange in
                    let fileURL = coordinatedFolder.appendingPathComponent(note.rawValue, isDirectory: false)
                    let previousData = try self.readDataIfPresent(fileURL)
                    let previous = try previousData.map { try self.decode($0, filename: note.rawValue) }
                    return MarkdownNoteChange(
                        note: note,
                        previousContent: previous,
                        replacementContent: snapshot[note]
                    )
                }
            }
            return MarkdownExportPreview(folderURL: folderURL, changes: changes)
        }
    }

    /// Revalidates the export preview, then atomically replaces each fixed destination file.
    /// Each file write is atomic; the file provider does not offer a transaction across all three files.
    func commitExport(_ preview: MarkdownExportPreview) throws {
        try withSecurityScope(preview.folderURL) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: preview.folderURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw MarkdownNotesError.notAFolder
            }

            try coordinatedWrite(preview.folderURL) { coordinatedFolder in
                // Check every file before changing any, so stale previews cannot silently overwrite edits.
                for change in preview.changes {
                    let target = coordinatedFolder.appendingPathComponent(change.note.rawValue, isDirectory: false)
                    let existingData = try self.readDataIfPresent(target)
                    let existing = try existingData.map { try self.decode($0, filename: change.note.rawValue) }
                    guard existing == change.previousContent else { throw MarkdownNotesError.stalePreview }
                }
                for change in preview.changes {
                    let target = coordinatedFolder.appendingPathComponent(change.note.rawValue, isDirectory: false)
                    try Data(change.replacementContent.utf8).write(to: target, options: .atomic)
                }
            }
        }
    }

    private func readExactlyThreeFiles(_ urls: [URL]) throws -> MemorySnapshot {
        guard urls.count == MemoryNote.allCases.count else {
            throw MarkdownNotesError.expectedExactlyThreeFiles
        }

        var contents: [MemoryNote: String] = [:]
        for url in urls {
            guard let note = MemoryNote(rawValue: url.lastPathComponent), contents[note] == nil else {
                throw MarkdownNotesError.duplicateOrUnknownFilename(url.lastPathComponent)
            }
            let data = try withSecurityScope(url) { try coordinatedRead(url) }
            contents[note] = try decode(data, filename: note.rawValue)
        }
        guard contents.count == MemoryNote.allCases.count else {
            throw MarkdownNotesError.expectedExactlyThreeFiles
        }
        return MemorySnapshot(contents: contents)
    }

    private func readDataIfPresent(_ url: URL) throws -> Data? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private func coordinatedRead(_ url: URL) throws -> Data {
        guard fileManager.fileExists(atPath: url.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return try coordinate(url, reading: true) { coordinatedURL in
            try Data(contentsOf: coordinatedURL)
        }
    }

    private func decode(_ data: Data, filename: String) throws -> String {
        guard data.count <= maximumNoteBytes else { throw MarkdownNotesError.noteTooLarge(filename) }
        guard let text = String(data: data, encoding: .utf8) else {
            throw MarkdownNotesError.unreadableUTF8(filename)
        }
        return text
    }

    private func withSecurityScope<T>(_ url: URL, operation: () throws -> T) rethrows -> T {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }
        return try operation()
    }

    private func coordinatedWrite<T>(_ folderURL: URL, operation: @escaping (URL) throws -> T) throws -> T {
        try coordinate(folderURL, reading: false, writeOptions: .forMerging, operation: operation)
    }

    private func coordinate<T>(
        _ url: URL,
        reading: Bool,
        writeOptions: NSFileCoordinator.WritingOptions = [],
        operation: @escaping (URL) throws -> T
    ) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let result = CoordinatedResult<T>()
        let coordinatedOperation = CoordinatedOperation(operation)
        var coordinationError: NSError?

        if reading {
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
                result.store(operation: coordinatedOperation.body, url: coordinatedURL)
            }
        } else {
            coordinator.coordinate(writingItemAt: url, options: writeOptions, error: &coordinationError) { coordinatedURL in
                result.store(operation: coordinatedOperation.body, url: coordinatedURL)
            }
        }

        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}

private final class CoordinatedOperation<Value>: @unchecked Sendable {
    let body: (URL) throws -> Value

    init(_ body: @escaping (URL) throws -> Value) {
        self.body = body
    }
}

/// NSFileCoordinator invokes its accessor synchronously. The lock also keeps this safe if that changes.
private final class CoordinatedResult<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?

    func store(operation: (URL) throws -> Value, url: URL) {
        lock.lock()
        defer { lock.unlock() }
        do {
            result = .success(try operation(url))
        } catch {
            result = .failure(error)
        }
    }

    func get() throws -> Value {
        lock.lock()
        defer { lock.unlock() }
        guard let result else { throw MarkdownNotesError.couldNotCoordinateFileAccess }
        return try result.get()
    }
}
