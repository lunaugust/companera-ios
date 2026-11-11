// swift-tools-version: 6.0
import PackageDescription

// Tests exercise app-owned chat/recording logic without loading a model,
// requesting permission, or requiring an iPhone.
let package = Package(
    name: "CompaneraCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "CompaneraCore", targets: ["CompaneraCore"])],
    targets: [
        .target(name: "CompaneraCore", path: "Companera/Features", exclude: [
            "Voice/SpeechRecognitionService.swift", "Voice/SpeechSynthesisService.swift", "Chat/ChatView.swift", "Chat/ModelProbeView.swift", "Memory/MemoryView.swift",
            "Memory/MarkdownNotesService.swift"
        ], sources: ["Chat/ChatController.swift", "Chat/OnDeviceModelAdapter.swift", "Chat/Qwen35ContextBudget.swift", "Memory/MemoryStore.swift", "Voice/SpeechContracts.swift"]),
        .testTarget(name: "CompaneraCoreTests", dependencies: ["CompaneraCore"])
    ]
)
