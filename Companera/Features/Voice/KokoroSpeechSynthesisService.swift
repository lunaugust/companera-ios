import AVFAudio
import CryptoKit
import Foundation
import KokoroTTS

private actor KokoroSynthesisEngine {
    private var model: KokoroTTSModel?

    func prepare(at directory: URL) async throws {
        guard model == nil else { return }
        model = try await KokoroTTSModel.fromPretrained(
            modelId: "aufklarer/Kokoro-82M-CoreML", cacheDir: directory,
            offlineMode: true, warmUp: true)
    }

    func synthesize(_ text: String, spanish: Bool) throws -> [Float] {
        guard let model else { throw KokoroOutputError.notReady }
        return try model.synthesize(text: text, voice: spanish ? "ef_dora" : "af_heart",
                                    language: spanish ? "es" : "en")
    }
}

private enum KokoroOutputError: LocalizedError, ConversationErrorDescription {
    case notReady, emptyAudio, missingManifest, unsafePath
    func description(for language: ConversationLanguage) -> String {
        switch self {
        case .notReady: language == .spanish ? "Kokoro todavía no está listo." : "Kokoro is not ready."
        case .emptyAudio: language == .spanish ? "Kokoro no produjo audio." : "Kokoro produced no audio."
        case .missingManifest: language == .spanish ? "Falta el manifiesto de archivos de Kokoro." : "The Kokoro file manifest is missing."
        case .unsafePath: language == .spanish ? "El manifiesto de Kokoro contiene una ruta no segura." : "The Kokoro file manifest contains an unsafe path."
        }
    }
    var errorDescription: String? { description(for: .english) }
}

/// Optional local TTS. Until its verified assets are ready, Apple speech remains
/// available. The voice session receives exactly one playback completion.
@MainActor
final class KokoroSpeechSynthesisService: DownloadableVoiceOutput {
    private let fallback = NativeSpeechSynthesisService()
    private let synthesis = KokoroSynthesisEngine()
    private let audioEngine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000,
                                       channels: 1, interleaved: false)!
    private var synthesisTask: Task<Void, Never>?
    private var operationID: UUID?
    private var completion: (@MainActor (SpeechPlaybackResult) -> Void)?
    private(set) var isVoiceModelReady = false

    init() {
        audioEngine.attach(player)
        audioEngine.connect(player, to: audioEngine.mainMixerNode, format: format)
    }

    func prepareInstalled() async {
        guard !isVoiceModelReady else { return }
        do {
            guard let directory = try await KokoroAssetStore.installedURL() else { return }
            try await synthesis.prepare(at: directory)
            isVoiceModelReady = true
        } catch {
            // The installed Apple voice remains usable; explicit retry reports errors.
        }
    }

    func installVoiceModel(progress: @escaping @MainActor (VoiceModelPreparationUpdate) -> Void) async throws {
        let directory = try await KokoroAssetStore.install(progress: progress)
        progress(.preparing)
        try await synthesis.prepare(at: directory)
        isVoiceModelReady = true
    }

    func isAvailable(languageCode: String) -> Bool {
        (isVoiceModelReady && (languageCode == "es-AR" || languageCode == "en-US"))
            || fallback.isAvailable(languageCode: languageCode)
    }

    func speakReply(_ text: String, languageCode: String) -> Bool {
        speakReply(text, languageCode: languageCode) { _ in }
    }

    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool {
        guard isVoiceModelReady, languageCode == "es-AR" || languageCode == "en-US" else {
            return fallback.speakReply(text, languageCode: languageCode, completion: completion)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(.failed)
            return false
        }
        stop()
        let id = UUID()
        operationID = id
        self.completion = completion
        synthesisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let samples = try await self.synthesis.synthesize(text, spanish: languageCode == "es-AR")
                try Task.checkCancellation()
                try self.play(samples, operation: id)
            } catch {
                guard self.operationID == id else { return }
                self.operationID = nil
                self.synthesisTask = nil
                let finished = self.completion
                self.completion = nil
                self.player.stop()
                self.audioEngine.stop()
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                _ = self.fallback.speakReply(text, languageCode: languageCode,
                                             completion: finished ?? { _ in })
            }
        }
        return true
    }

    private func play(_ samples: [Float], operation id: UUID) throws {
        guard operationID == id, !samples.isEmpty, samples.count < Int(UInt32.max),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw KokoroOutputError.emptyAudio }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        if !audioEngine.isRunning { try audioEngine.start() }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.finish(id, result: .finished) }
        }
        player.play()
    }

    private func finish(_ id: UUID, result: SpeechPlaybackResult) {
        guard operationID == id else { return }
        operationID = nil
        synthesisTask = nil
        player.stop()
        audioEngine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let finished = completion
        completion = nil
        finished?(result)
    }

    func stop() {
        fallback.stop()
        synthesisTask?.cancel()
        if let operationID { finish(operationID, result: .cancelled) }
    }
}

private enum KokoroAssetStore {
    private struct Manifest: Decodable, Sendable {
        let repository: String
        let revision: String
        let files: [PinnedFile]
        let totalBytes: Int64
        enum CodingKeys: String, CodingKey {
            case repository, revision, files
            case totalBytes = "total_bytes"
        }
    }
    private struct PinnedFile: Decodable, Sendable {
        let path: String
        let bytes: Int64
        let sha256: String
    }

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

    private static func manifest() throws -> Manifest {
        guard let url = Bundle.main.url(forResource: "kokoro-model-manifest", withExtension: "json")
        else { throw KokoroOutputError.missingManifest }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        guard manifest.repository == "aufklarer/Kokoro-82M-CoreML",
              manifest.revision == "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4",
              manifest.files.count == 20,
              manifest.files.reduce(Int64(0), { $0 + $1.bytes }) == manifest.totalBytes else {
            throw KokoroOutputError.missingManifest
        }
        return manifest
    }

    private static func directory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("Kokoro-d21aa979", isDirectory: true)
    }

    private static func fileURL(_ file: PinnedFile, in directory: URL) throws -> URL {
        let parts = file.path.split(separator: "/")
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !file.path.hasPrefix("/") else { throw KokoroOutputError.unsafePath }
        return directory.appendingPathComponent(file.path)
    }

    static func installedURL() async throws -> URL? {
        let manifest = try manifest()
        return try await Task.detached(priority: .utility) {
            let directory = try directory()
            guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
            for file in manifest.files { try verify(file, at: fileURL(file, in: directory)) }
            return directory
        }.value
    }

    @MainActor static func install(progress: @escaping @MainActor (VoiceModelPreparationUpdate) -> Void) async throws -> URL {
        if let directory = try? await installedURL() { return directory }
        let manifest = try manifest()
        let destination = try directory()
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent("Kokoro-d21aa979.partial", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var stagingValues = URLResourceValues()
        stagingValues.isExcludedFromBackup = true
        var stagingDirectory = staging
        try stagingDirectory.setResourceValues(stagingValues)
        var completed: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let url = try fileURL(file, in: staging)
            let resume = url.appendingPathExtension("resume")
            if FileManager.default.fileExists(atPath: url.path) {
                if (try? await Task.detached(priority: .utility, operation: {
                    try verify(file, at: url)
                }).value) != nil {
                    try? FileManager.default.removeItem(at: resume)
                    completed += file.bytes
                    progress(.downloading(Double(completed) / Double(manifest.totalBytes)))
                    continue
                }
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let remote = URL(string: "https://huggingface.co/\(manifest.repository)/resolve/\(manifest.revision)/\(file.path)")!
            let priorBytes = completed
            let sink = ProgressSink { received in
                let percent = Int(min(100, Double(priorBytes + received) / Double(manifest.totalBytes) * 100))
                progress(.downloading(Double(percent) / 100))
            }
            defer { sink.active = false }
            progress(.downloading(Double(completed) / Double(manifest.totalBytes)))
            let (temporary, response) = try await download(from: remote, resumeAt: resume,
                                                           delegate: DownloadProgress(sink: sink))
            sink.active = false
            guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
                throw KokoroOutputError.notReady
            }
            try FileManager.default.moveItem(at: temporary, to: url)
            progress(.verifying)
            try await Task.detached(priority: .utility) { try verify(file, at: url) }.value
            try? FileManager.default.removeItem(at: resume)
            completed += file.bytes
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: staging, to: destination)
        var installed = destination
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try installed.setResourceValues(values)
        return destination
    }

    @MainActor private static func download(from remote: URL, resumeAt resume: URL,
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
                // The saved transfer can expire; restart this file from its pinned URL.
            }
        }
        do {
            return try await URLSession.shared.download(from: remote, delegate: delegate)
        } catch {
            if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                try? data.write(to: resume, options: .atomic)
            }
            throw error
        }
    }

    private static func verify(_ file: PinnedFile, at url: URL) throws {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) == file.bytes else {
            throw KokoroOutputError.notReady
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == file.sha256 else {
            throw KokoroOutputError.notReady
        }
    }
}
