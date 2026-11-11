import Foundation

/// The only Markdown files that can be imported, exported, or updated as memory.
enum MemoryNote: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case profile = "Perfil.md"
    case interests = "Intereses.md"
    case goals = "Objetivos.md"

    var id: String { rawValue }
}

/// A value snapshot of the three personal memory notes. It contains no chat transcript.
struct MemorySnapshot: Equatable, Sendable {
    private var contents: [MemoryNote: String]

    init(contents: [MemoryNote: String] = [:]) {
        self.contents = Dictionary(uniqueKeysWithValues: MemoryNote.allCases.map {
            ($0, contents[$0] ?? "")
        })
    }

    subscript(_ note: MemoryNote) -> String {
        contents[note, default: ""]
    }

    var notes: [MemoryNote: String] { contents }
}

/// A proposed memory edit. Constructing a proposal never writes to disk.
struct MemoryProposal: Equatable, Sendable {
    let note: MemoryNote
    let content: String
}

enum MemoryStoreError: LocalizedError {
    case invalidProposal
    case changedSincePreview
    case invalidMemoryDirectory

    var errorDescription: String? {
        switch self {
        case .invalidProposal:
            "El recuerdo debe tener entre 1 y 1200 caracteres."
        case .changedSincePreview:
            "La memoria cambió desde la vista previa. Volvé a revisar antes de reemplazarla."
        case .invalidMemoryDirectory:
            "No se pudo acceder a la carpeta local de memoria."
        }
    }
}

/// Persistent app-local storage for the three allowlisted notes.
/// The chat transcript is intentionally not represented or persisted here.
actor LocalMemoryStore {
    static func makeDefault(fileManager: FileManager = .default) throws -> LocalMemoryStore {
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = appSupport.appendingPathComponent("Companera/Memory", isDirectory: true)
        return LocalMemoryStore(directory: directory, fileManager: fileManager)
    }

    private let directory: URL
    private let fileManager: FileManager

    /// `directory` is injectable for previews and isolated consumers; production should use `makeDefault`.
    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    func snapshot() throws -> MemorySnapshot {
        try prepareDirectory()
        var contents: [MemoryNote: String] = [:]
        for note in MemoryNote.allCases {
            let url = localURL(for: note)
            guard fileManager.fileExists(atPath: url.path) else {
                contents[note] = ""
                continue
            }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            contents[note] = text
        }
        return MemorySnapshot(contents: contents)
    }

    /// Replaces all three notes only if the local state still matches the state shown in the preview.
    func replaceAll(with replacement: MemorySnapshot, expecting expected: MemorySnapshot) throws {
        let current = try snapshot()
        guard current == expected else { throw MemoryStoreError.changedSincePreview }
        try writeAll(replacement)
    }

    /// Call only after the user explicitly approves the proposal shown in the UI.
    /// There is no implicit save path for model output.
    @discardableResult
    func approveAndAdd(_ proposal: MemoryProposal) throws -> Bool {
        let entry = proposal.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty, entry.count <= 1200 else { throw MemoryStoreError.invalidProposal }

        var current = try snapshot()
        let existing = current[proposal.note]
        guard !existing.contains(entry) else { return false }

        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let date = Self.localISODate()
        let addition = "\(separator)\n## Recuerdo aprobado · \(date)\n\n- \(entry)\n"
        var updated = current.notes
        updated[proposal.note] = existing + addition
        current = MemorySnapshot(contents: updated)
        try writeAll(current)
        return true
    }

    private func prepareDirectory() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let resolvedDirectory = directory.standardizedFileURL.resolvingSymlinksInPath()
        guard resolvedDirectory == directory.standardizedFileURL else {
            throw MemoryStoreError.invalidMemoryDirectory
        }
    }

    private func localURL(for note: MemoryNote) -> URL {
        directory.appendingPathComponent(note.rawValue, isDirectory: false)
    }

    private func writeAll(_ snapshot: MemorySnapshot) throws {
        try prepareDirectory()
        // Each note is atomically replaced. The fixed enum-to-filename mapping prevents path traversal.
        for note in MemoryNote.allCases {
            try Data(snapshot[note].utf8).write(to: localURL(for: note), options: .atomic)
        }
    }

    private static func localISODate() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: .now)
    }
}
