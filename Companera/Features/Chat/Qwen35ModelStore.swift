import CryptoKit
import Foundation

/// Downloads exact, reviewed files over HTTPS and only publishes a complete,
/// checksummed directory. No model weights are included in the IPA.
enum Qwen35ModelStore {
    private struct PinnedFile: Sendable {
        let name: String
        let url: URL
        let bytes: Int64
        let sha256: String
    }

    private static let candidate = "https://huggingface.co/DreamFoundries/Qwen3.5-2B-8bit/resolve/3212227ea0c612279c75597e2045c29a34910218/"
    private static let files: [PinnedFile] = [
        .init(name: "model.safetensors", url: URL(string: candidate + "model.safetensors")!, bytes: 2_000_043_615, sha256: "83b2de89f09d18522cdf9f7da4a5f6167deb42965dee405f805852e2f18de79d"),
        .init(name: "tokenizer.json", url: URL(string: candidate + "tokenizer.json")!, bytes: 19_989_325, sha256: "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"),
        .init(name: "config.json", url: URL(string: candidate + "config.json")!, bytes: 2_625, sha256: "562a3d5264ec78616357528b4f8095de0d398ce0d25d462df978627c9de75bb0"),
        .init(name: "tokenizer_config.json", url: URL(string: candidate + "tokenizer_config.json")!, bytes: 1_161, sha256: "95c557768e6b88a7128befc7bfd3c7de50e5d51af9b8b33a9f4dee0e04f99679"),
        .init(name: "chat_template.jinja", url: URL(string: candidate + "chat_template.jinja")!, bytes: 7_755, sha256: "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"),
        .init(name: "model.safetensors.index.json", url: URL(string: candidate + "model.safetensors.index.json")!, bytes: 60_786, sha256: "d233c6e841b70f564703ddeb69fd6cd7bad07bc8f9974a8a47b9cf5b1edaa313"),
    ]

    @MainActor private final class ProgressSink {
        var active = true
        let report: @MainActor (Int64) -> Void
        init(report: @escaping @MainActor (Int64) -> Void) { self.report = report }
    }

    private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let sink: ProgressSink
        init(sink: ProgressSink) { self.sink = sink }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            Task { @MainActor in
                if sink.active { sink.report(totalBytesWritten) }
            }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) { }
    }

    private static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return root.appendingPathComponent("Qwen35-2B-8bit-3212227e", isDirectory: true)
    }

    static func verifiedInstalledURL() async throws -> URL? {
        try await Task.detached(priority: .utility) {
            let folder = try directory()
            guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
            for file in files { try verify(folder.appendingPathComponent(file.name), against: file) }
            return folder
        }.value
    }

    @MainActor static func install(status: @escaping @MainActor (String) -> Void) async throws -> URL {
        if let installed = try? await verifiedInstalledURL() { return installed }
        let destination = try directory()
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent("Qwen35-2B-8bit-3212227e.partial", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var stagingValues = URLResourceValues()
        stagingValues.isExcludedFromBackup = true
        var stagingDirectory = staging
        try stagingDirectory.setResourceValues(stagingValues)
        var completedBytes: Int64 = 0
        let totalBytes = files.reduce(Int64(0)) { $0 + $1.bytes }
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let local = staging.appendingPathComponent(file.name)
            let resume = staging.appendingPathComponent(file.name + ".resume")
            if FileManager.default.fileExists(atPath: local.path) {
                if (try? await Task.detached(priority: .utility, operation: {
                    try verify(local, against: file)
                }).value) != nil {
                    try? FileManager.default.removeItem(at: resume)
                    completedBytes += file.bytes
                    status("Modelo verificado: \(Int(Double(completedBytes) / Double(totalBytes) * 100))%")
                    continue
                }
                try FileManager.default.removeItem(at: local)
            }
            status("Descargando \(file.name) (\(index + 1)/\(files.count))…")
            let priorBytes = completedBytes
            let sink = ProgressSink { received in
                let percent = Int(min(100, Double(priorBytes + received) / Double(totalBytes) * 100))
                status("Descargando modelo: \(percent)% (\(file.name))")
            }
            defer { sink.active = false }
            let delegate = DownloadProgress(sink: sink)
            let (temporary, response) = try await download(file, resumeAt: resume, delegate: delegate)
            sink.active = false
            guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
                throw StoreError.invalidResponse
            }
            try FileManager.default.moveItem(at: temporary, to: local)
            status("Verificando \(file.name) (\(index + 1)/\(files.count))…")
            try await Task.detached(priority: .utility) { try verify(local, against: file) }.value
            completedBytes += file.bytes
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: staging, to: destination)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var installed = destination
        try installed.setResourceValues(values)
        return destination
    }

    @MainActor private static func download(_ file: PinnedFile, resumeAt resume: URL,
                                            delegate: DownloadProgress) async throws -> (URL, URLResponse) {
        if let data = try? Data(contentsOf: resume) {
            do {
                let result = try await URLSession.shared.download(resumeFrom: data, delegate: delegate)
                try? FileManager.default.removeItem(at: resume)
                return result
            } catch {
                if let refreshed = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    try? refreshed.write(to: resume, options: .atomic)
                    throw error
                }
                try? FileManager.default.removeItem(at: resume)
                try Task.checkCancellation()
                // A saved resume blob can expire after the system cleans its
                // temporary file. Restart that one file from its pinned URL.
            }
        }
        do {
            return try await URLSession.shared.download(from: file.url, delegate: delegate)
        } catch {
            if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                try? data.write(to: resume, options: .atomic)
            }
            throw error
        }
    }

    private static func verify(_ url: URL, against file: PinnedFile) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size.map(Int64.init) == file.bytes else { throw StoreError.mismatch(file.name) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            hash.update(data: data)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == file.sha256 else { throw StoreError.mismatch(file.name) }
    }

    private enum StoreError: LocalizedError {
        case invalidResponse, mismatch(String)
        var errorDescription: String? {
            switch self {
            case .invalidResponse: "El servidor no entregó el archivo esperado."
            case .mismatch(let name): "El archivo \(name) no coincide con la versión verificada."
            }
        }
    }
}
