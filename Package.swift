// swift-tools-version: 6.0
import PackageDescription
import Foundation

// Tests exercise app-owned chat/recording logic without loading a model,
// requesting permission, or requiring an iPhone.
let package: Package
if ProcessInfo.processInfo.environment["COMPANERA_XTOOL_QWEN35_DOWNLOAD_BUILD"] == "1" {
    package = Package(
        name: "CompaneraQwen35DownloadCheck",
        platforms: [.iOS("27.0")],
        products: [.library(name: "CompaneraQwen35DownloadCheck", targets: ["CompaneraQwen35DownloadCheck"])],
        targets: [
            .target(name: "CompaneraQwen35DownloadCheck", path: "Companera",
                    sources: ["Qwen35DownloadCheckApp.swift", "Features/Chat/Qwen35ModelStore.swift"],
                    resources: [.copy("Qwen35Resources")])
        ]
    )
} else if ProcessInfo.processInfo.environment["COMPANERA_XTOOL_QWEN35_PROBE_BUILD"] == "1" {
    package = Package(
        name: "CompaneraQwen35Probe",
        platforms: [.iOS("27.0")],
        products: [.library(name: "CompaneraQwen35Probe", targets: ["CompaneraQwen35Probe"])],
        dependencies: [
            .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", revision: "3b339ad6e3b3f44c8121ecff5131c7fd55e075e6"),
            .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.3.0")
        ],
        targets: [
            .target(name: "CompaneraQwen35Probe", dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ], path: "Companera", sources: ["Qwen35ProbeApp.swift", "Features/Chat/Qwen35ContextBudget.swift", "Features/Chat/CompanionPrompt.swift", "Features/Chat/Qwen35ModelStore.swift"],
                resources: [.copy("Qwen35Resources")])
        ]
    )
} else if ProcessInfo.processInfo.environment["COMPANERA_XTOOL_QWEN35_INTEGRATED_BUILD"] == "1"
       || ProcessInfo.processInfo.environment["COMPANERA_XTOOL_BUILD"] == "1" {
    package = Package(
        name: "Companera",
        platforms: [.iOS("27.0")],
        products: [.library(name: "Companera", targets: ["Companera"])],
        dependencies: [
            .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", revision: "3b339ad6e3b3f44c8121ecff5131c7fd55e075e6"),
            .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.3.0"),
            .package(path: "Vendor/KokoroRuntime")
        ],
        targets: [
            .target(name: "Companera", dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "KokoroTTS", package: "KokoroRuntime")
            ], path: "Companera",
                exclude: ["Qwen35ProbeApp.swift", "Qwen35DownloadCheckApp.swift", "ModelResources", "Features/Chat/ModelProbeView.swift"],
                resources: [.copy("Qwen35Resources")],
                swiftSettings: [.define("QWEN35_INTEGRATED")])
        ]
    )
} else if ProcessInfo.processInfo.environment["COMPANERA_XTOOL_QWEN25_ROLLBACK_BUILD"] == "1" {
    package = Package(
        name: "Companera",
        platforms: [.iOS("27.0")],
        products: [.library(name: "Companera", targets: ["Companera"])],
        dependencies: [
            .package(url: "https://github.com/apple/coreai-models.git", revision: "0bfb548d15729b49c1e2c9049e46548626db98ae"),
            .package(path: "Vendor/KokoroRuntime")
        ],
        targets: [
            .target(
                name: "Companera",
                dependencies: [
                    .product(name: "CoreAILM", package: "coreai-models"),
                    .product(name: "KokoroTTS", package: "KokoroRuntime")
                ],
                path: "Companera",
                exclude: ["Qwen35ProbeApp.swift", "Qwen35DownloadCheckApp.swift", "Qwen35Resources", "ModelResources", "Features/Chat/Qwen35ContextBudget.swift", "Features/Chat/Qwen35ModelStore.swift", "Features/Chat/Qwen35ChatModelAdapter.swift"],
                swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
            )
        ]
    )
} else {
package = Package(
    name: "CompaneraCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "CompaneraCore", targets: ["CompaneraCore"])],
    targets: [
        .target(name: "CompaneraCore", path: "Companera/Features", exclude: [
            "Voice/SpeechRecognitionService.swift", "Voice/SpeechSynthesisService.swift", "Voice/KokoroSpeechSynthesisService.swift", "Voice/VoiceConversationView.swift", "Chat/ChatView.swift", "Chat/ChatComponents.swift", "Chat/ModelProbeView.swift", "Memory/MemoryView.swift",
            "Memory/MarkdownNotesService.swift", "Chat/Qwen35ModelStore.swift", "Chat/Qwen35ChatModelAdapter.swift"
        ], sources: ["Chat/ChatController.swift", "Chat/OnDeviceModelAdapter.swift", "Chat/Qwen35ContextBudget.swift", "Chat/CompanionPrompt.swift", "Memory/MemoryStore.swift", "Voice/SpeechContracts.swift"]),
        .testTarget(name: "CompaneraCoreTests", dependencies: ["CompaneraCore"])
    ]
)
}
