import SwiftUI

struct ChatView: View {
    @State private var draft = ""
    @State private var selectedLanguage: ConversationLanguage = .spanish
    @State private var showingModelStatus = false

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    modelStatus
                    welcome
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .background(Color(red: 0.97, green: 0.96, blue: 0.93))

            composer
        }
        .background(Color(red: 0.97, green: 0.96, blue: 0.93))
        .toolbar(.hidden, for: .navigationBar)
        .alert("Modelo local pendiente", isPresented: $showingModelStatus) {
            Button("Entendido", role: .cancel) { }
        } message: {
            Text("La integración del modelo se hará después de validar su tamaño y funcionamiento en un iPhone compatible.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.87, green: 0.91, blue: 0.84))
                    .frame(width: 42, height: 42)
                Image(systemName: "sparkle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(red: 0.28, green: 0.42, blue: 0.33))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Compañera")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.20, green: 0.29, blue: 0.23))
                Text("Un espacio para vos")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                Picker("Idioma", selection: $selectedLanguage) {
                    ForEach(ConversationLanguage.allCases) { language in
                        Text(language.label).tag(language)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                    Text(selectedLanguage.shortLabel)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(red: 0.28, green: 0.42, blue: 0.33))
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Color(red: 0.93, green: 0.95, blue: 0.90), in: Capsule())
            }
            .accessibilityLabel("Idioma de conversación")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(Color(red: 0.99, green: 0.985, blue: 0.97))
    }

    private var modelStatus: some View {
        Button {
            showingModelStatus = true
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text("Preparando modelo local")
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
            }
            .foregroundStyle(Color(red: 0.43, green: 0.40, blue: 0.32))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.white.opacity(0.8), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Hola, estoy acá.")
                .font(.system(size: 30, weight: .regular, design: .rounded))
                .foregroundStyle(Color(red: 0.20, green: 0.29, blue: 0.23))

            Text("Este espacio es para pensar en voz alta, ordenar ideas o simplemente charlar.")
                .font(.system(size: 16))
                .lineSpacing(5)
                .foregroundStyle(Color(red: 0.36, green: 0.39, blue: 0.35))

            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                Text("Tus conversaciones no se guardan")
                    .font(.system(size: 12))
            }
            .foregroundStyle(.secondary)
            .padding(.top, 5)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.99, green: 0.985, blue: 0.97), in: RoundedRectangle(cornerRadius: 22))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Escribí un mensaje…", text: $draft, axis: .vertical)
                .font(.system(size: 16))
                .lineLimit(1...5)
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .background(Color(red: 0.96, green: 0.955, blue: 0.93), in: RoundedRectangle(cornerRadius: 20))
                .accessibilityLabel("Mensaje")

            Button {
                showingModelStatus = true
            } label: {
                Image(systemName: "mic")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color(red: 0.28, green: 0.42, blue: 0.33))
                    .background(Color(red: 0.93, green: 0.95, blue: 0.90), in: Circle())
            }
            .accessibilityLabel("Entrada de voz, disponible próximamente")

            Button {
                showingModelStatus = true
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.white)
                    .background(Color(red: 0.28, green: 0.42, blue: 0.33), in: Circle())
            }
            .accessibilityLabel("Enviar mensaje")
        }
        .frame(maxWidth: 660)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.99, green: 0.985, blue: 0.97))
    }
}

private enum ConversationLanguage: String, CaseIterable, Identifiable {
    case spanish
    case english

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spanish: "Español (Argentina)"
        case .english: "English"
        }
    }

    var shortLabel: String {
        switch self {
        case .spanish: "ES"
        case .english: "EN"
        }
    }
}

#Preview {
    NavigationStack {
        ChatView()
    }
}
