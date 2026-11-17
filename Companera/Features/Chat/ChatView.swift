import SwiftUI
import AVFAudio

private struct VoicePresentation: Identifiable {
    let id = UUID()
    let coordinator: VoiceConversationCoordinator
}

struct ChatView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var composerFocused: Bool
    @AppStorage("appearance") private var appearance = ChatAppearance.dark.rawValue
    @State private var chat = ChatView.makeChat()
    @State private var showingMemory = false
    @State private var confirmReset = false
    @State private var showingModel = false
    @State private var voicePresentation: VoicePresentation?
    @State private var nearBottom = true
    @State private var measuredNearBottom = true
    @State private var readerScrolling = false
    @MainActor private static func makeChat() -> ChatController {
#if DEBUG && targetEnvironment(simulator)
        if let preview = ProcessInfo.processInfo.environment["COMPANERA_UI_PREVIEW"] {
            let input: any SpeechInput = preview.hasPrefix("voice") ? SimulatorPreviewSpeechInput() : NativeSpeechRecognitionService()
            let output: any SpeechOutput = preview.hasPrefix("voice") ? SimulatorPreviewSpeechOutput() : NativeSpeechSynthesisService()
            let chat = ChatController(model: SimulatorPreviewModel(), speechInput: input, speechOutput: output)
            if ["chat", "keyboard", "accessibility"].contains(preview) {
                chat.messages = [
                    ChatMessage(role: .user, text: "Hoy tuve un día difícil y quiero ordenar mis ideas.", isComplete: true),
                    ChatMessage(role: .assistant, text: "Estoy acá para escucharte. **Podemos ir de a poco.**\n\n- ¿Qué fue lo que más te costó?\n- ¿Hay algo que te haya hecho bien?", isComplete: true)
                ]
                chat.draft = "Me gustaría empezar por…"
            }
            return chat
        }
#endif
#if QWEN35_INTEGRATED
        return ChatController(model: Qwen35ChatModelAdapter(), speechInput: NativeSpeechRecognitionService(), speechOutput: KokoroSpeechSynthesisService())
#else
        return ChatController(model: OnDeviceModelAdapter(), speechInput: NativeSpeechRecognitionService(), speechOutput: KokoroSpeechSynthesisService())
#endif
    }

    private var effectiveDynamicTypeSize: DynamicTypeSize {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["COMPANERA_UI_PREVIEW"]?.contains("accessibility") == true { return .accessibility3 }
#endif
        return dynamicTypeSize
    }
    private var es: Bool { chat.language == .spanish }
    private var buildID: String {
        Bundle.main.object(forInfoDictionaryKey: "CompaneraBuildCommit") as? String ?? "local-unidentified"
    }
    private var statusLabel: String {
        guard !es else { return chat.status }
        if chat.status.hasPrefix("Modelo verificado: ") {
            return chat.status.replacingOccurrences(of: "Modelo verificado: ", with: "Model verified: ")
        }
        if chat.status.hasPrefix("Descargando modelo: ") {
            return chat.status.replacingOccurrences(of: "Descargando modelo: ", with: "Downloading model: ")
        }
        if chat.status.hasPrefix("Descargando ") {
            return chat.status.replacingOccurrences(of: "Descargando ", with: "Downloading ")
        }
        if chat.status.hasPrefix("Verificando ") {
            return chat.status.replacingOccurrences(of: "Verificando ", with: "Verifying ")
        }
        switch chat.status {
        case "Abriendo memoria local…": return "Opening local memory…"
        case "Cargando modelo local…": return "Loading local model…"
        case "Preparando modelo local…": return "Preparing local model…"
        case "Modelo local listo": return "Local model ready"
        case "No se pudo cargar el modelo": return "Couldn't load the model"
        case "Respondiendo en el iPhone…": return "Responding on iPhone…"
        case "Error del modelo local": return "Local model error"
        default: return chat.status
        }
    }
    private var effectiveScheme: ColorScheme { ChatAppearance(rawValue: appearance)?.scheme ?? colorScheme }
    private var palette: ChatPalette { ChatPalette(scheme: effectiveScheme) }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeaderView(chat: chat, appearance: $appearance, statusLabel: statusLabel, surface: palette.surface, es: es,
                           showMemory: { showingMemory = true }, openVoice: openVoice,
                           showModel: { showingModel = true },
                           newConversation: {
                               if chat.messages.isEmpty && chat.draft.isEmpty { Task { await chat.newConversation() } }
                               else { confirmReset = true }
                           })
            if !chat.isModelReady {
                ChatModelPreparationView(chat: chat, statusLabel: statusLabel, accent: palette.accent, es: es)
            } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: ChatLayout.messageSeparation) {
                        if chat.messages.isEmpty { welcome }
                        ForEach(chat.messages) { message in
                            ChatMessageView(message: message, surface: palette.surface,
                                            increasedContrast: colorSchemeContrast == .increased, es: es,
                                            readAloud: { chat.readAloud($0) },
                                            proposeMemory: { chat.memoryDraft = $0; showingMemory = true })
                                .id(message.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: 620).padding(.horizontal, ChatLayout.horizontalInset).padding(.vertical, ChatLayout.messageSeparation)
                    .frame(maxWidth: .infinity)
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height - geometry.containerSize.height - geometry.contentOffset.y <= 80
                } action: { _, value in
                    measuredNearBottom = value
                    if readerScrolling { nearBottom = value }
                }
                .onScrollPhaseChange { _, phase in
                    readerScrolling = phase != .idle && phase != .animating
                    if readerScrolling || phase == .idle { nearBottom = measuredNearBottom }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !nearBottom {
                        Button {
                            nearBottom = true
                            if reduceMotion { proxy.scrollTo("bottom", anchor: .bottom) }
                            else { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                        } label: {
                            Image(systemName: "arrow.down").frame(width: ChatLayout.touchTarget, height: ChatLayout.touchTarget).background(palette.surface, in: Circle())
                        }.accessibilityLabel(es ? "Volver al último mensaje" : "Return to latest message").padding()
                    }
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if nearBottom { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            ChatComposerView(chat: chat, focus: $composerFocused, dynamicTypeSize: effectiveDynamicTypeSize,
                             increasedContrast: colorSchemeContrast == .increased, surface: palette.surface, accent: palette.accent,
                             accentForeground: palette.accentForeground, placeholderColor: palette.placeholder, es: es,
                             openVoice: openVoice)
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .tint(palette.accent)
        .preferredColorScheme(ChatAppearance(rawValue: appearance)?.scheme)
#if DEBUG && targetEnvironment(simulator)
        .environment(\.dynamicTypeSize, effectiveDynamicTypeSize)
#endif
        .task {
            await chat.start()
#if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["COMPANERA_UI_PREVIEW"]?.hasPrefix("voice") == true { openVoice() }
            if ProcessInfo.processInfo.environment["COMPANERA_UI_PREVIEW"] == "keyboard" {
                try? await Task.sleep(for: .milliseconds(400))
                composerFocused = true
            }
#endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                voicePresentation?.coordinator.interruptSession()
                Task { await chat.cancelRecording() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            voicePresentation?.coordinator.interruptSession()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            voicePresentation?.coordinator.interruptSession()
        }
        .sheet(isPresented: $showingMemory) { MemoryView(chat: chat) }
        .fullScreenCover(item: $voicePresentation) { presentation in
            VoiceConversationView(voice: presentation.coordinator, language: chat.language) {
                let recovered = presentation.coordinator.endAndRecoverTranscript()
                if !recovered.isEmpty {
                    chat.draft = [chat.draft, recovered].filter { !$0.isEmpty }.joined(separator: " ")
                }
                voicePresentation = nil
            }
        }
        .confirmationDialog(es ? "¿Empezar una conversación nueva?" : "Start a new conversation?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button(es ? "Empezar de nuevo" : "Start over", role: .destructive) { Task { await chat.newConversation() } }
        } message: { Text(es ? "Se borrará esta conversación. Tus recuerdos aprobados se conservan." : "This conversation will be cleared. Your approved memories will remain.") }
        .sheet(isPresented: $showingModel) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(es ? "Modelo local" : "Local model").font(.title2.bold())
#if QWEN35_INTEGRATED
                    Text("Qwen3.5 2B 8-bit").font(.headline)
#else
                    Text("Qwen2.5 1.5B Instruct").font(.headline)
#endif
                    Text(statusLabel)
#if QWEN35_INTEGRATED
                    Text(buildID).font(.caption).textSelection(.enabled)
                    Text(chat.modelDiagnostics).textSelection(.enabled)
#endif
                    if !chat.isModelReady && !chat.isModelLoading {
                        if chat.needsModelDownload {
                            Button(es ? "Descargar modelo" : "Download model") { Task { await chat.installModel() } }
                                .frame(minHeight: ChatLayout.touchTarget).buttonStyle(.borderedProminent)
                        } else {
                            Button(es ? "Reintentar" : "Retry") { Task { await chat.start() } }
                                .frame(minHeight: ChatLayout.touchTarget).buttonStyle(.borderedProminent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .presentationDetents([.medium, .large])
        }
        .alert(es ? "Faltan recursos de voz" : "Speech assets needed", isPresented: $chat.needsSpeechAssets) {
            Button(es ? "Instalar" : "Install") { Task { await chat.toggleRecording(installMissingAssets: true) } }
            Button(es ? "Escribir" : "Type", role: .cancel) { }
        } message: { Text(es ? "iOS necesita descargar los recursos de voz para este idioma." : "iOS needs to download speech assets for this language.") }
        .alert("Compañera", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("OK") { chat.errorMessage = nil }
        } message: { Text(verbatim: chat.errorMessage ?? "") }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "sparkle").font(.title2).foregroundStyle(palette.accent)
            Text(es ? "Estoy acá. ¿Cómo venís hoy?" : "I'm here. How are you today?").font(.title2.weight(.medium))
            Text(es ? "Tus conversaciones no se guardan." : "Your conversations aren't saved.").font(.caption).foregroundStyle(.secondary)
            ForEach(es ? ["Quiero ordenar mis ideas", "Necesito hablar de algo"] : ["I'd like to sort out my thoughts", "I need to talk about something"], id: \.self) { starter in
                Button(starter) { chat.draft = starter }.buttonStyle(.bordered).tint(palette.accent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 35)
    }

    private func openVoice() {
        guard let coordinator = chat.makeVoiceCoordinator() else { return }
        composerFocused = false
        voicePresentation = VoicePresentation(coordinator: coordinator)
    }


}

#if DEBUG && targetEnvironment(simulator)
@MainActor private final class SimulatorPreviewSpeechSession: SpeechSession {
    let updates: AsyncThrowingStream<SpeechRecognitionUpdate, Error>
    private let continuation: AsyncThrowingStream<SpeechRecognitionUpdate, Error>.Continuation
    init() {
        let pair = AsyncThrowingStream<SpeechRecognitionUpdate, Error>.makeStream()
        updates = pair.stream
        continuation = pair.continuation
    }
    func finish() async { continuation.finish() }
    func cancel() async { continuation.finish() }
}

@MainActor private struct SimulatorPreviewSpeechInput: SpeechInput {
    func start(language: SpeechInputLanguage, installMissingAssets: Bool,
               onAssetProgress: (@Sendable (Double) -> Void)?) async throws -> any SpeechSession {
        SimulatorPreviewSpeechSession()
    }
}

@MainActor private final class SimulatorPreviewSpeechOutput: VoiceSpeechOutput {
    func isAvailable(languageCode: String) -> Bool { true }
    func stop() { }
    func speakReply(_ text: String, languageCode: String) -> Bool { true }
    func speakReply(_ text: String, languageCode: String,
                    completion: @escaping @MainActor (SpeechPlaybackResult) -> Void) -> Bool {
        completion(.finished)
        return true
    }
}

@MainActor private final class SimulatorPreviewModel: ChatModel {
    func load() async throws { }
    func generate(_ request: ChatRequest, onPartial: @MainActor (String) -> Void) async throws -> String {
        let response = "Estoy acá para escucharte."
        onPartial(response)
        return response
    }
}
#endif

#Preview { ChatView() }
