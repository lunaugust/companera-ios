import Foundation
#if canImport(AVFAudio)
import AVFAudio
#endif

public enum SpeechServiceError: LocalizedError, Sendable {
    case microphonePermissionDenied
    case speechUnavailable
    case unsupportedLocale(String)
    case speechAssetsNotInstalled(String)
    case audioInputUnavailable
    case audioSetupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            "Se necesita permiso para usar el micrófono. También podés escribir tu mensaje."
        case .speechUnavailable:
            "El reconocimiento de voz no está disponible en este dispositivo."
        case .unsupportedLocale(let locale):
            "El reconocimiento de voz no está disponible para \(locale) en este dispositivo."
        case .speechAssetsNotInstalled(let locale):
            "Faltan los recursos de voz para \(locale). Conectate a internet para instalarlos o escribí tu mensaje."
        case .audioInputUnavailable:
            "No se encontró una entrada de audio disponible."
        case .audioSetupFailed(let reason):
            "No se pudo iniciar el micrófono: \(reason)"
        }
    }
}

public enum SpeechInputLanguage: String, CaseIterable, Sendable {
    case spanishArgentina = "es-AR"
    case englishUnitedStates = "en-US"
}

public enum SpeechRecognitionUpdate: Sendable {
    case transcript(text: String, isFinal: Bool)
}

@MainActor
protocol SpeechSession: AnyObject, Sendable {
    var updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error> { get }
    func finish() async
    func cancel() async
}

@MainActor
protocol SpeechInput {
    func start(language: SpeechInputLanguage, installMissingAssets: Bool,
               onAssetProgress: (@Sendable (Double) -> Void)?) async throws -> any SpeechSession
}

@MainActor
protocol SpeechOutput {
    func stop()
    func speakReply(_ text: String, languageCode: String) -> Bool
}

enum RecordingState { case idle, preparing, recording, stopping }

struct TranscriptAccumulator {
    private var finalized = ""
    private var partial = ""
    mutating func append(_ text: String, isFinal: Bool) -> String {
        if isFinal {
            finalized = [finalized, text].filter { !$0.isEmpty }.joined(separator: " ")
            partial = ""
        } else { partial = text }
        return [finalized, partial].filter { !$0.isEmpty }.joined(separator: " ")
    }
}


#if canImport(AVFAudio)
/// Created outside any actor so the system may invoke the block on its audio
/// service queue. The sink owns synchronization and must never touch UI state.
protocol AudioBufferSink: Sendable {
    func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime?)
}

enum AudioTapCallback {
    nonisolated static func make(for sink: any AudioBufferSink) -> AVAudioNodeTapBlock {
        { buffer, time in sink.append(buffer, at: time) }
    }
}
#endif
