import SwiftUI

struct VoiceConversationView: View {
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
                }.accessibilityLabel(showTranscript
                    ? (es ? "Ocultar transcripción" : "Hide transcript")
                    : (es ? "Mostrar transcripción" : "Show transcript"))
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
                        Text(verbatim: voice.transcript).multilineTextAlignment(.center).textSelection(.enabled)
                    }
                    if let error = voice.errorMessage {
                        Text(verbatim: error).font(.callout).multilineTextAlignment(.center)
                    }
                    if let progress = voice.assetProgress, progress < 1 { ProgressView(value: progress) }
                }.frame(maxWidth: .infinity).padding(.horizontal, 30).padding(.vertical, 20)
            }
            if voice.state == .listening {
                Button { voice.finishTurn() } label: {
                    Text(es ? "Terminar de hablar" : "Finish speaking").frame(minHeight: ChatLayout.touchTarget)
                }.buttonStyle(.bordered)
            } else if voice.state == .speaking {
                Button { voice.interruptPlayback() } label: {
                    Text(es ? "Interrumpir" : "Interrupt").frame(minHeight: ChatLayout.touchTarget)
                }.buttonStyle(.bordered)
            } else if voice.state == .interrupted {
                Button { voice.resume() } label: {
                    Text(es ? "Reanudar" : "Resume").frame(minHeight: ChatLayout.touchTarget)
                }.buttonStyle(.bordered)
            } else if voice.state == .failed {
                VStack {
                    Button { voice.start() } label: {
                        Text(es ? "Reintentar" : "Retry").frame(minHeight: ChatLayout.touchTarget)
                    }
                    if voice.needsSpeechAssets {
                        Button { voice.start(installMissingAssets: true) } label: {
                            Text(es ? "Instalar recursos de voz" : "Install speech assets").frame(minHeight: ChatLayout.touchTarget)
                        }
                    }
                    Button(action: end) {
                        Text(es ? "Volver a escribir" : "Return to typing").frame(minHeight: ChatLayout.touchTarget)
                    }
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
