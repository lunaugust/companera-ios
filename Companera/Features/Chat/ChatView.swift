import SwiftUI

struct ChatView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var chat = ChatController(model: OnDeviceModelAdapter(), speechInput: NativeSpeechRecognitionService(),
                                                      speechOutput: NativeSpeechSynthesisService())
    @State private var showingMemory = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        HStack {
                            if chat.status.hasPrefix("Preparando") { ProgressView() }
                            Text(chat.status).font(.caption).foregroundStyle(.secondary)
                            if let progress = chat.speechProgress, progress < 1 {
                                Text("Voz \(Int(progress * 100)) %").font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if chat.messages.isEmpty { welcome }
                        ForEach(chat.messages) { message in
                            bubble(message).id(message.id)
                        }
                    }
                    .frame(maxWidth: 620)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    if let id = chat.messages.last?.id {
                        withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
            composer
        }
        .background(Color(red: 0.97, green: 0.96, blue: 0.93))
        .preferredColorScheme(.light)
        .task { await chat.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await chat.cancelRecording() } }
        }
        .sheet(isPresented: $showingMemory) { MemoryView(chat: chat) }
        .alert("Faltan recursos de voz", isPresented: $chat.needsSpeechAssets) {
            Button("Instalar") { Task { await chat.toggleRecording(installMissingAssets: true) } }
            Button("Escribir", role: .cancel) { }
        } message: {
            Text("iOS necesita descargar los recursos de voz para este idioma. Podés seguir escribiendo mientras tanto.")
        }
        .alert("Compañera", isPresented: Binding(
            get: { chat.errorMessage != nil },
            set: { if !$0 { chat.errorMessage = nil } }
        )) {
            Button("Entendido") { chat.errorMessage = nil }
        } message: {
            Text(chat.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkle")
                .foregroundStyle(.green)
                .frame(width: 42, height: 42)
                .background(.green.opacity(0.12), in: Circle())
            VStack(alignment: .leading) {
                Text("Compañera").font(.headline)
                Text("Un espacio para vos").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showingMemory = true } label: { Image(systemName: "book.closed") }
                .accessibilityLabel("Memoria")
            Menu {
                Picker("Idioma", selection: $chat.language) {
                    ForEach(ConversationLanguage.allCases) { language in
                        Text(language.label).tag(language)
                    }
                }
                Toggle("Leer respuestas en voz alta", isOn: $chat.speakReplies)
            } label: { Label(chat.language.shortLabel, systemImage: "globe") }
                .accessibilityLabel("Idioma y voz")
        }
        .padding(16)
        .background(.white)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(chat.language == .spanish ? "Hola, estoy acá." : "Hi, I'm here.")
                .font(.system(size: 30, design: .rounded))
            Text(chat.language == .spanish
                 ? "Este espacio es para pensar en voz alta, ordenar ideas o simplemente charlar."
                 : "A place to think out loud, sort through ideas, or just talk.")
            Label("Tus conversaciones no se guardan", systemImage: "lock.fill")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private func bubble(_ message: ChatMessage) -> some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 10) {
                Text(message.text.isEmpty ? "…" : message.text).textSelection(.enabled)
                if message.role == .assistant && message.isComplete {
                    Button("Proponer como recuerdo") {
                        chat.memoryDraft = message.text
                        showingMemory = true
                    }.font(.caption)
                }
            }
            .padding(14)
            .background(message.role == .user ? Color.green.opacity(0.14) : .white,
                        in: RoundedRectangle(cornerRadius: 18))
            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Escribí un mensaje…", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(12)
                .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityLabel("Mensaje")
            Button { Task { await chat.toggleRecording() } } label: {
                Group {
                    if chat.recordingState == .preparing || chat.recordingState == .stopping {
                        ProgressView()
                    } else {
                        Image(systemName: chat.isRecording ? "stop.fill" : "mic")
                    }
                }
                .frame(width: 44, height: 44)
            }
            .disabled(!chat.canToggleRecording)
            .accessibilityLabel(chat.isRecording ? "Detener grabación" : "Dictar mensaje")
            Button { Task { await chat.send() } } label: {
                Image(systemName: "arrow.up")
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.white)
                    .background(.green, in: Circle())
            }
            .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.canSend)
            .accessibilityLabel("Enviar mensaje")
        }
        .frame(maxWidth: 660)
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(.white)
    }
}

#Preview { ChatView() }
