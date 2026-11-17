import SwiftUI
import UIKit

enum ChatAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

enum ChatLayout {
    static let horizontalInset: CGFloat = 20
    static let messageSeparation: CGFloat = 24
    static let touchTarget: CGFloat = 44
}

struct ChatPalette {
    let scheme: ColorScheme
    var canvas: Color { scheme == .dark ? Color(red: 0.063, green: 0.075, blue: 0.067) : Color(red: 0.96, green: 0.97, blue: 0.95) }
    var surface: Color { scheme == .dark ? Color(red: 0.125, green: 0.149, blue: 0.133) : .white }
    var accent: Color { scheme == .dark ? Color(red: 0.66, green: 0.81, blue: 0.70) : Color(red: 0.20, green: 0.38, blue: 0.27) }
    var accentForeground: Color { scheme == .dark ? .black : .white }
    var placeholder: Color { scheme == .dark ? Color(red: 0.68, green: 0.72, blue: 0.69) : Color(red: 0.40, green: 0.44, blue: 0.41) }
}

struct ChatModelPreparationView: View {
    @Bindable var chat: ChatController
    let statusLabel: String
    let accent: Color
    let es: Bool

    var body: some View {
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
                if chat.needsModelDownload {
                    Button(es ? "Descargar modelo Qwen3.5 (2,02 GB)" : "Download Qwen3.5 model (2.02 GB)") {
                        Task { await chat.installModel() }
                    }.frame(minHeight: ChatLayout.touchTarget).buttonStyle(.borderedProminent)
                } else {
                    Button(es ? "Reintentar" : "Retry") { Task { await chat.start() } }
                        .frame(minHeight: ChatLayout.touchTarget).buttonStyle(.borderedProminent)
                }
            }
            Spacer()
        }.padding(24).frame(maxWidth: 450).frame(maxWidth: .infinity)
    }
}

struct ChatMenuView: View {
    @Bindable var chat: ChatController
    @Binding var appearance: String
    let surface: Color
    let es: Bool
    let showMemory: () -> Void
    let openVoice: () -> Void

    var body: some View {
        Menu {
            Button(es ? "Memoria" : "Memory", systemImage: "book.closed", action: showMemory)
            Button(es ? "Conversación por voz" : "Voice conversation", systemImage: "waveform", action: openVoice)
                .disabled(!chat.isModelReady || !chat.canSend)
            Picker(es ? "Idioma" : "Language", selection: $chat.language) {
                ForEach(ConversationLanguage.allCases) { Text($0.label).tag($0) }
            }
            Toggle(es ? "Leer respuestas en voz alta" : "Read replies aloud", isOn: $chat.speakReplies)
            if chat.canInstallVoiceModel {
                Button(chat.isVoiceModelReady ? (es ? "Kokoro listo" : "Kokoro ready") :
                        chat.isVoiceModelInstalling ? (es ? "Descargando Kokoro…" : "Downloading Kokoro…") :
                        (es ? "Descargar voz Kokoro (334 MB)" : "Download Kokoro voice (334 MB)"), systemImage: "waveform") {
                    Task { await chat.installVoiceModel() }
                }.disabled(chat.isVoiceModelReady || chat.isVoiceModelInstalling)
                if !chat.voiceModelStatus.isEmpty { Text(verbatim: chat.voiceModelStatus) }
            }
            Picker(es ? "Apariencia" : "Appearance", selection: $appearance) {
                Text(es ? "Sistema" : "System").tag(ChatAppearance.system.rawValue)
                Text(es ? "Claro" : "Light").tag(ChatAppearance.light.rawValue)
                Text(es ? "Oscuro" : "Dark").tag(ChatAppearance.dark.rawValue)
            }
        } label: {
            Image(systemName: "line.3.horizontal").frame(width: 44, height: 44)
                .background(surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(es ? "Menú" : "Menu")
    }
}

struct ChatHeaderView: View {
    @Bindable var chat: ChatController
    @Binding var appearance: String
    let statusLabel: String
    let surface: Color
    let es: Bool
    let showMemory: () -> Void
    let openVoice: () -> Void
    let showModel: () -> Void
    let newConversation: () -> Void

    var body: some View {
        HStack {
            ChatMenuView(chat: chat, appearance: $appearance, surface: surface, es: es,
                         showMemory: showMemory, openVoice: openVoice)
            Spacer()
            Button(action: showModel) {
                VStack(spacing: 2) {
                    Text("Compañera").font(.headline)
                    Text(statusLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: 220, minHeight: ChatLayout.touchTarget)
            }.buttonStyle(.plain)
            Spacer()
            Button(action: newConversation) {
                Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
            }.accessibilityLabel(es ? "Nueva conversación" : "New conversation")
        }.padding(.horizontal, 18).padding(.vertical, 8)
    }
}

struct ChatMessageView: View {
    let message: ChatMessage
    let surface: Color
    let increasedContrast: Bool
    let es: Bool
    let readAloud: (String) -> Void
    let proposeMemory: (String) -> Void

    var body: some View {
        HStack(alignment: .top) {
            if message.role == .user { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if message.role == .assistant {
                        MarkdownProse(text: message.text.isEmpty ? "…" : message.text)
                    } else {
                        Text(verbatim: message.text).font(.body).lineSpacing(5)
                            .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(increasedContrast ? Color.primary : .clear, lineWidth: 1))
                    }
                }
                .textSelection(.enabled)
                .contextMenu { messageActions }
                if message.role == .assistant && message.isComplete {
                    Menu { messageActions } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).foregroundStyle(.secondary)
                    }.accessibilityLabel(es ? "Acciones del mensaje" : "Message actions")
                }
            }
            if message.role == .assistant { Spacer(minLength: 0) }
        }
    }

    @ViewBuilder private var messageActions: some View {
        Button(es ? "Copiar" : "Copy", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = message.text
        }
        if message.role == .assistant && message.isComplete {
            Button(es ? "Leer en voz alta" : "Read aloud", systemImage: "speaker.wave.2") {
                readAloud(message.text)
            }
            Button(es ? "Proponer como recuerdo" : "Propose memory", systemImage: "book.badge.plus") {
                proposeMemory(message.text)
            }
        }
    }
}

struct ChatComposerView: View {
    @Bindable var chat: ChatController
    let focus: FocusState<Bool>.Binding
    let dynamicTypeSize: DynamicTypeSize
    let increasedContrast: Bool
    let surface: Color
    let accent: Color
    let accentForeground: Color
    let placeholderColor: Color
    let es: Bool
    let openVoice: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button(es ? "Conversación por voz" : "Voice conversation", systemImage: "waveform", action: openVoice)
                    .disabled(!chat.isModelReady || !chat.canSend)
                Button(chat.isRecording ? (es ? "Terminar dictado" : "Finish dictation") : (es ? "Dictar mensaje" : "Dictate message"), systemImage: "mic") {
                    Task { await chat.toggleRecording() }
                }.disabled(!chat.canToggleRecording)
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            TextField("", text: $chat.draft,
                      prompt: Text(es ? "Escribí un mensaje…" : "Write a message…").foregroundColor(placeholderColor), axis: .vertical)
                .lineLimit(1...(dynamicTypeSize.isAccessibilitySize ? 3 : 5))
                .focused(focus).padding(.vertical, 12)
                .accessibilityLabel(es ? "Mensaje" : "Message")
            if chat.isGenerating {
                Button { chat.stopGeneration() } label: { primaryIcon("stop.fill") }
                    .accessibilityLabel(es ? "Detener respuesta" : "Stop response")
            } else if !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { Task { await chat.send() } } label: { primaryIcon("arrow.up") }
                    .disabled(!chat.canSend || !chat.isModelReady)
                    .accessibilityLabel(es ? "Enviar mensaje" : "Send message")
            } else {
                Button(action: openVoice) { primaryIcon("waveform") }
                    .disabled(!chat.isModelReady || !chat.canSend)
                    .accessibilityLabel(es ? "Conversación por voz" : "Voice conversation")
            }
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(increasedContrast ? Color.primary : .clear, lineWidth: 1))
        .frame(maxWidth: 660).padding(.horizontal, 18).padding(.bottom, 8).frame(maxWidth: .infinity)
    }

    private func primaryIcon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 44, height: 44)
            .background(accent, in: Circle()).foregroundStyle(accentForeground)
    }
}

/// Preserve paragraph, list, and fenced-code boundaries while the response streams.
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

    private func inlineMarkdown(_ source: String) -> Text {
        let displayed = displayText(source)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: displayed, options: options) else {
            return Text(verbatim: displayed)
        }
        return Text(attributed)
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
                    inlineMarkdown(block.text).font(.body).lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
