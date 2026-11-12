import SwiftUI
import UIKit
import AVFAudio

private enum ChatAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

private struct VoicePresentation: Identifiable {
    let id = UUID()
    let coordinator: VoiceConversationCoordinator
}

struct ChatView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var composerFocused: Bool
    @AppStorage("appearance") private var appearance = ChatAppearance.dark.rawValue
    @State private var chat = ChatView.makeChat()
    @State private var showingMemory = false
    @State private var confirmReset = false
    @State private var showingModel = false
    @State private var voicePresentation: VoicePresentation?
    @State private var nearBottom = true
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
        return ChatController(model: OnDeviceModelAdapter(), speechInput: NativeSpeechRecognitionService(), speechOutput: NativeSpeechSynthesisService())
    }

    private var effectiveDynamicTypeSize: DynamicTypeSize {
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["COMPANERA_UI_PREVIEW"]?.contains("accessibility") == true { return .accessibility3 }
#endif
        return dynamicTypeSize
    }
    private var es: Bool { chat.language == .spanish }
    private var statusLabel: String {
        guard !es else { return chat.status }
        switch chat.status {
        case "Preparando modelo local…": return "Preparing local model…"
        case "Modelo local listo": return "Local model ready"
        case "No se pudo cargar el modelo": return "Couldn't load the model"
        case "Respondiendo en el iPhone…": return "Responding on iPhone…"
        case "Error del modelo local": return "Local model error"
        default: return chat.status
        }
    }
    private var effectiveScheme: ColorScheme { ChatAppearance(rawValue: appearance)?.scheme ?? colorScheme }
    private var canvas: Color { effectiveScheme == .dark ? Color(red: 0.063, green: 0.075, blue: 0.067) : Color(red: 0.96, green: 0.97, blue: 0.95) }
    private var surface: Color { effectiveScheme == .dark ? Color(red: 0.125, green: 0.149, blue: 0.133) : .white }
    private var accent: Color {
        effectiveScheme == .dark ? Color(red: 0.66, green: 0.81, blue: 0.70) : Color(red: 0.20, green: 0.38, blue: 0.27)
    }
    private var accentForeground: Color { effectiveScheme == .dark ? .black : .white }
    private var placeholderColor: Color {
        effectiveScheme == .dark ? Color(red: 0.68, green: 0.72, blue: 0.69) : Color(red: 0.40, green: 0.44, blue: 0.41)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !chat.isModelReady {
                modelPreparation
            } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        if chat.messages.isEmpty { welcome }
                        ForEach(chat.messages) { message in messageView(message).id(message.id) }
                        Color.clear.frame(height: 1).id("bottom")
                            .onScrollVisibilityChange { nearBottom = $0 }
                    }
                    .frame(maxWidth: 620).padding(.horizontal, 20).padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                }
                .overlay(alignment: .bottomTrailing) {
                    if !nearBottom {
                        Button { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                            Image(systemName: "arrow.down").frame(width: 44, height: 44).background(surface, in: Circle())
                        }.accessibilityLabel(es ? "Volver al último mensaje" : "Return to latest message").padding()
                    }
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if nearBottom { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            composer
            }
        }
        .background(canvas.ignoresSafeArea())
        .tint(accent)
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
                let recovered = presentation.coordinator.recoverableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !recovered.isEmpty {
                    chat.draft = [chat.draft, recovered].filter { !$0.isEmpty }.joined(separator: " ")
                }
                presentation.coordinator.end()
                voicePresentation = nil
            }
        }
        .confirmationDialog(es ? "¿Empezar una conversación nueva?" : "Start a new conversation?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button(es ? "Empezar de nuevo" : "Start over", role: .destructive) { Task { await chat.newConversation() } }
        } message: { Text(es ? "Se borrará esta conversación. Tus recuerdos aprobados se conservan." : "This conversation will be cleared. Your approved memories will remain.") }
        .alert(es ? "Modelo local" : "Local model", isPresented: $showingModel) {
            Button("OK", role: .cancel) { }
            if !chat.isModelReady && !chat.isModelLoading { Button(es ? "Reintentar" : "Retry") { Task { await chat.start() } } }
        } message: { Text("Qwen2.5 1.5B Instruct\n\(statusLabel)") }
        .alert(es ? "Faltan recursos de voz" : "Speech assets needed", isPresented: $chat.needsSpeechAssets) {
            Button(es ? "Instalar" : "Install") { Task { await chat.toggleRecording(installMissingAssets: true) } }
            Button(es ? "Escribir" : "Type", role: .cancel) { }
        } message: { Text(es ? "iOS necesita descargar los recursos de voz para este idioma." : "iOS needs to download speech assets for this language.") }
        .alert("Compañera", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("OK") { chat.errorMessage = nil }
        } message: { Text(chat.errorMessage ?? "") }
    }

    private var modelPreparation: some View {
        VStack(spacing: 20) {
            Spacer()
            if chat.isModelLoading {
                ProgressView().controlSize(.large)
            } else {
                Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(accent)
            }
            Text(statusLabel).font(.title3.weight(.medium)).multilineTextAlignment(.center)
            Text(es ? "El modelo se prepara en tu iPhone. Podés abrir el menú para revisar los ajustes." : "The model prepares on your iPhone. You can open the menu to review settings.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !chat.isModelLoading {
                Button(es ? "Reintentar" : "Retry") { Task { await chat.start() } }.buttonStyle(.borderedProminent)
            }
            Spacer()
        }.padding(24).frame(maxWidth: 450).frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack {
            Menu {
                Button(es ? "Memoria" : "Memory", systemImage: "book.closed") { showingMemory = true }
                Picker(es ? "Idioma" : "Language", selection: $chat.language) {
                    ForEach(ConversationLanguage.allCases) { Text($0.label).tag($0) }
                }
                Toggle(es ? "Leer respuestas en voz alta" : "Read replies aloud", isOn: $chat.speakReplies)
                Picker(es ? "Apariencia" : "Appearance", selection: $appearance) {
                    Text(es ? "Sistema" : "System").tag(ChatAppearance.system.rawValue)
                    Text(es ? "Claro" : "Light").tag(ChatAppearance.light.rawValue)
                    Text(es ? "Oscuro" : "Dark").tag(ChatAppearance.dark.rawValue)
                }
            } label: { Image(systemName: "line.3.horizontal").frame(width: 44, height: 44).background(surface, in: RoundedRectangle(cornerRadius: 14)) }
                .accessibilityLabel(es ? "Menú" : "Menu")
            Spacer()
            Button { showingModel = true } label: {
                VStack(spacing: 2) {
                    Text("Compañera").font(.headline)
                    Text(statusLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: 220)
            }.buttonStyle(.plain)
            Spacer()
            Button {
                if chat.messages.isEmpty && chat.draft.isEmpty { Task { await chat.newConversation() } }
                else { confirmReset = true }
            } label: { Image(systemName: "square.and.pencil").frame(width: 44, height: 44) }
                .accessibilityLabel(es ? "Nueva conversación" : "New conversation")
        }.padding(.horizontal, 18).padding(.vertical, 8)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "sparkle").font(.title2).foregroundStyle(accent)
            Text(es ? "Estoy acá. ¿Cómo venís hoy?" : "I'm here. How are you today?").font(.title2.weight(.medium))
            Text(es ? "Tus conversaciones no se guardan." : "Your conversations aren't saved.").font(.caption).foregroundStyle(.secondary)
            ForEach(es ? ["Quiero ordenar mis ideas", "Necesito hablar de algo"] : ["I'd like to sort out my thoughts", "I need to talk about something"], id: \.self) { starter in
                Button(starter) { chat.draft = starter }.buttonStyle(.bordered).tint(accent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 35)
    }

    private func messageView(_ message: ChatMessage) -> some View {
        HStack(alignment: .top) {
            if message.role == .user { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if message.role == .assistant {
                        MarkdownProse(text: message.text.isEmpty ? "…" : message.text)
                    } else {
                        Text(LocalizedStringKey(message.text)).font(.body).lineSpacing(5)
                            .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(colorSchemeContrast == .increased ? Color.primary : .clear, lineWidth: 1))
                    }
                }
                .textSelection(.enabled)
                .contextMenu { messageActions(message) }
                if message.role == .assistant && message.isComplete {
                    Menu { messageActions(message) } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).foregroundStyle(.secondary)
                    }.accessibilityLabel(es ? "Acciones del mensaje" : "Message actions")
                }
            }
            if message.role == .assistant { Spacer(minLength: 0) }
        }
    }

    @ViewBuilder private func messageActions(_ message: ChatMessage) -> some View {
        Button(es ? "Copiar" : "Copy", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = message.text
        }
        if message.role == .assistant && message.isComplete {
            Button(es ? "Leer en voz alta" : "Read aloud", systemImage: "speaker.wave.2") {
                chat.readAloud(message.text)
            }
            Button(es ? "Proponer como recuerdo" : "Propose memory", systemImage: "book.badge.plus") {
                chat.memoryDraft = message.text; showingMemory = true
            }
        }
    }

    private func openVoice() {
        guard let coordinator = chat.makeVoiceCoordinator() else { return }
        composerFocused = false
        voicePresentation = VoicePresentation(coordinator: coordinator)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button(es ? "Conversación por voz" : "Voice conversation", systemImage: "waveform") { openVoice() }
                    .disabled(!chat.isModelReady || !chat.canSend)
                Button(chat.isRecording ? (es ? "Terminar dictado" : "Finish dictation") : (es ? "Dictar mensaje" : "Dictate message"), systemImage: "mic") { Task { await chat.toggleRecording() } }
                    .disabled(!chat.canToggleRecording)
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            TextField("", text: $chat.draft,
                      prompt: Text(es ? "Escribí un mensaje…" : "Write a message…").foregroundColor(placeholderColor), axis: .vertical)
                .lineLimit(1...(effectiveDynamicTypeSize.isAccessibilitySize ? 3 : 5)).focused($composerFocused).padding(.vertical, 12).accessibilityLabel(es ? "Mensaje" : "Message")
            if chat.isGenerating {
                Button { chat.stopGeneration() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(accentForeground) }
                    .accessibilityLabel(es ? "Detener respuesta" : "Stop response")
            } else if !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { Task { await chat.send() } } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(accentForeground) }
                    .disabled(!chat.canSend || !chat.isModelReady).accessibilityLabel(es ? "Enviar mensaje" : "Send message")
            } else {
                Button { openVoice() } label: { Image(systemName: "waveform").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(accentForeground) }
                    .disabled(!chat.isModelReady || !chat.canSend).accessibilityLabel(es ? "Conversación por voz" : "Voice conversation")
            }
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(colorSchemeContrast == .increased ? Color.primary : .clear, lineWidth: 1))
        .frame(maxWidth: 660).padding(.horizontal, 18).padding(.bottom, 8).frame(maxWidth: .infinity)
    }
}

/// Preserve paragraph, list, and fenced-code boundaries while the response streams.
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

private struct MarkdownProse: View {
    let text: String
    private struct Block: Identifiable {
        let id: Int
        let text: String
        let isCode: Bool
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var lines: [String] = []
        var inCode = false
        func flush() {
            guard !lines.isEmpty else { return }
            result.append(Block(id: result.count, text: lines.joined(separator: "\n"), isCode: inCode))
            lines.removeAll()
        }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                flush()
                inCode.toggle()
            } else if !inCode && line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                lines.append(line)
            }
        }
        flush()
        return result
    }

    private func displayText(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            let prefix = line.prefix { $0 == " " || $0 == "\t" }
            let content = line.dropFirst(prefix.count)
            if content.hasPrefix("- ") || content.hasPrefix("* ") || content.hasPrefix("+ ") {
                return String(prefix) + "• " + String(content.dropFirst(2))
            }
            return line
        }.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(blocks) { block in
                if block.isCode {
                    ScrollView(.horizontal) {
                        Text(verbatim: block.text).font(.system(.body, design: .monospaced))
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text(LocalizedStringKey(displayText(block.text))).font(.body).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VoiceConversationView: View {
    @Bindable var voice: VoiceConversationCoordinator
    let language: ConversationLanguage
    let end: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showTranscript = true
    @State private var didStart = false
    private var es: Bool { language == .spanish }
    private let sage = Color(red: 0.66, green: 0.81, blue: 0.70)

    private var label: String {
        switch voice.state {
        case .preparing: es ? "Preparando micrófono" : "Preparing microphone"
        case .listening: es ? "Te escucho" : "Listening"
        case .finishingTurn, .generating: es ? "Preparando respuesta" : "Preparing a reply"
        case .speaking: es ? "Hablando" : "Speaking"
        case .muted: es ? "Micrófono pausado" : "Microphone muted"
        case .interrupted: es ? "Conversación pausada" : "Conversation paused"
        case .failed: es ? "No se pudo continuar" : "Couldn't continue"
        case .ended: es ? "Conversación terminada" : "Conversation ended"
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                Text("Compañera").font(.headline)
                Spacer()
                Button { showTranscript.toggle() } label: {
                    Image(systemName: showTranscript ? "text.bubble.fill" : "text.bubble").frame(width: 44, height: 44)
                }.accessibilityLabel(es ? "Mostrar u ocultar transcripción" : "Show or hide transcript")
                    .accessibilityValue(showTranscript ? "Visible" : (es ? "Oculta" : "Hidden"))
            }.padding(.horizontal, 20)
            ScrollView {
                VStack(spacing: 24) {
                    ZStack {
                        Circle().fill(sage.opacity(0.10)).frame(width: 230, height: 230).blur(radius: 28)
                        Circle().fill(sage.opacity(0.18)).frame(width: 150, height: 150).blur(radius: 18)
                        Circle().fill(sage).frame(width: 32, height: 32).blur(radius: 3)
                    }.scaleEffect(reduceMotion ? 1 : 1 + CGFloat(min(voice.level, 0.3)))
                        .accessibilityHidden(true)
                    Text(label).font(.title2.weight(.medium)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    if showTranscript && !voice.transcript.isEmpty {
                        Text(voice.transcript).multilineTextAlignment(.center).textSelection(.enabled)
                    }
                    if let error = voice.errorMessage {
                        Text(error).font(.callout).multilineTextAlignment(.center)
                    }
                    if let progress = voice.assetProgress, progress < 1 { ProgressView(value: progress) }
                }.frame(maxWidth: .infinity).padding(.horizontal, 30).padding(.vertical, 20)
            }
            if voice.state == .listening {
                Button(es ? "Terminar de hablar" : "Finish speaking") { voice.finishTurn() }.buttonStyle(.bordered)
            } else if voice.state == .speaking {
                Button(es ? "Interrumpir" : "Interrupt") { voice.interruptPlayback() }.buttonStyle(.bordered)
            } else if voice.state == .interrupted {
                Button(es ? "Reanudar" : "Resume") { voice.resume() }.buttonStyle(.bordered)
            } else if voice.state == .failed {
                VStack {
                    Button(es ? "Reintentar" : "Retry") { voice.start() }
                    Button(es ? "Instalar recursos de voz" : "Install speech assets") { voice.start(installMissingAssets: true) }
                }.buttonStyle(.bordered)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 32) { muteButton; endButton }
                VStack(spacing: 8) { muteButton; endButton }
            }.padding(.horizontal, 20).padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.063, green: 0.075, blue: 0.067).ignoresSafeArea())
        .foregroundStyle(.white).tint(sage).preferredColorScheme(.dark)
        .task {
            guard !didStart else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            didStart = true
            voice.start()
        }
        .onDisappear { voice.end() }
    }

    private var muteButton: some View {
        Button { voice.setMuted(!voice.muted) } label: {
            Label(voice.muted ? (es ? "Activar" : "Unmute") : (es ? "Pausar" : "Mute"), systemImage: voice.muted ? "mic.slash.fill" : "mic.fill")
                .frame(minWidth: 110, minHeight: 48)
        }.buttonStyle(.bordered).disabled(voice.state == .ended || voice.state == .failed)
    }

    private var endButton: some View {
        Button(role: .destructive, action: end) {
            Label(es ? "Terminar" : "End", systemImage: "xmark")
                .foregroundStyle(Color(red: 0.063, green: 0.075, blue: 0.067))
                .frame(minWidth: 110, minHeight: 48)
        }.buttonStyle(.borderedProminent)
    }
}

#Preview { ChatView() }
