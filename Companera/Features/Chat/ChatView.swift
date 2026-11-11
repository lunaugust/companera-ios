import SwiftUI

private enum ChatAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

struct ChatView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appearance") private var appearance = ChatAppearance.dark.rawValue
    @State private var chat = ChatController(model: OnDeviceModelAdapter(), speechInput: NativeSpeechRecognitionService(), speechOutput: NativeSpeechSynthesisService())
    @State private var showingMemory = false
    @State private var confirmReset = false
    @State private var showingModel = false
    @State private var nearBottom = true
    private var es: Bool { chat.language == .spanish }
    private var effectiveScheme: ColorScheme { ChatAppearance(rawValue: appearance)?.scheme ?? colorScheme }
    private var canvas: Color { effectiveScheme == .dark ? Color(red: 0.063, green: 0.075, blue: 0.067) : Color(red: 0.96, green: 0.97, blue: 0.95) }
    private var surface: Color { effectiveScheme == .dark ? Color(red: 0.125, green: 0.149, blue: 0.133) : .white }
    private let accent = Color(red: 0.55, green: 0.72, blue: 0.60)

    var body: some View {
        VStack(spacing: 0) {
            header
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
        .background(canvas.ignoresSafeArea())
        .tint(accent)
        .preferredColorScheme(ChatAppearance(rawValue: appearance)?.scheme)
        .task { await chat.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await chat.cancelRecording() } }
        }
        .sheet(isPresented: $showingMemory) { MemoryView(chat: chat) }
        .confirmationDialog(es ? "¿Empezar una conversación nueva?" : "Start a new conversation?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button(es ? "Empezar de nuevo" : "Start over", role: .destructive) { Task { await chat.newConversation() } }
        } message: { Text(es ? "Se borrará esta conversación. Tus recuerdos aprobados se conservan." : "This conversation will be cleared. Your approved memories will remain.") }
        .alert(es ? "Modelo local" : "Local model", isPresented: $showingModel) {
            Button("OK", role: .cancel) { }
            if !chat.isModelReady { Button(es ? "Reintentar" : "Retry") { Task { await chat.start() } } }
        } message: { Text("Qwen2.5 1.5B Instruct\n\(chat.status)") }
        .alert(es ? "Faltan recursos de voz" : "Speech assets needed", isPresented: $chat.needsSpeechAssets) {
            Button(es ? "Instalar" : "Install") { Task { await chat.toggleRecording(installMissingAssets: true) } }
            Button(es ? "Escribir" : "Type", role: .cancel) { }
        } message: { Text(es ? "iOS necesita descargar los recursos de voz para este idioma." : "iOS needs to download speech assets for this language.") }
        .alert("Compañera", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("OK") { chat.errorMessage = nil }
        } message: { Text(chat.errorMessage ?? "") }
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
                    Text(chat.status).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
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
            Text(LocalizedStringKey(message.text.isEmpty ? "…" : message.text))
                .font(.body).lineSpacing(5).textSelection(.enabled)
                .padding(message.role == .user ? 14 : 0)
                .background(message.role == .user ? surface : .clear, in: RoundedRectangle(cornerRadius: 18))
                .contextMenu {
                    if message.role == .assistant && message.isComplete {
                        Button(es ? "Proponer como recuerdo" : "Propose memory", systemImage: "book.badge.plus") {
                            chat.memoryDraft = message.text; showingMemory = true
                        }
                    }
                }
            if message.role == .assistant { Spacer(minLength: 0) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button(chat.isRecording ? (es ? "Terminar dictado" : "Finish dictation") : (es ? "Dictar mensaje" : "Dictate message"), systemImage: "mic") { Task { await chat.toggleRecording() } }
                    .disabled(!chat.canToggleRecording)
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            TextField(es ? "Escribí un mensaje…" : "Write a message…", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5).padding(.vertical, 12).accessibilityLabel(es ? "Mensaje" : "Message")
            if chat.isGenerating {
                Button { chat.stopGeneration() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(.black) }
                    .accessibilityLabel(es ? "Detener respuesta" : "Stop response")
            } else if !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { Task { await chat.send() } } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(.black) }
                    .disabled(!chat.canSend || !chat.isModelReady).accessibilityLabel(es ? "Enviar mensaje" : "Send message")
            } else {
                Button { Task { await chat.toggleRecording() } } label: { Image(systemName: chat.isRecording ? "stop.fill" : "mic.fill").frame(width: 44, height: 44).background(accent, in: Circle()).foregroundStyle(.black) }
                    .disabled(!chat.canToggleRecording).accessibilityLabel(chat.isRecording ? (es ? "Terminar dictado" : "Finish dictation") : (es ? "Dictar mensaje" : "Dictate message"))
            }
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 24))
        .frame(maxWidth: 660).padding(.horizontal, 18).padding(.bottom, 8).frame(maxWidth: .infinity)
    }
}

#Preview { ChatView() }
