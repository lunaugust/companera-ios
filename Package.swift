// swift-tools-version: 6.0
import PackageDescription
import Foundation

// Tests exercise app-owned chat/recording logic without loading a model,
// requesting permission, or requiring an iPhone.
let package: Package
if ProcessInfo.processInfo.environment["COMPANERA_XTOOL_BUILD"] == "1" {
    package = Package(
        name: "Companera",
        platforms: [.iOS("27.0")],
        products: [.library(name: "Companera", targets: ["Companera"])],
        dependencies: [
            .package(url: "https://github.com/apple/coreai-models.git", revision: "0bfb548d15729b49c1e2c9049e46548626db98ae")
        ],
        targets: [
            .target(
                name: "Companera",
                dependencies: [.product(name: "CoreAILM", package: "coreai-models")],
                path: "Companera",
                exclude: ["Qwen35ProbeApp.swift", "Qwen35Resources", "ModelResources", "Features/Chat/Qwen35ContextBudget.swift"],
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
            "Voice/SpeechRecognitionService.swift", "Voice/SpeechSynthesisService.swift", "Chat/ChatView.swift", "Chat/ModelProbeView.swift", "Memory/MemoryView.swift",
            "Memory/MarkdownNotesService.swift"
        ], sources: ["Chat/ChatController.swift", "Chat/OnDeviceModelAdapter.swift", "Chat/Qwen35ContextBudget.swift", "Memory/MemoryStore.swift", "Voice/SpeechContracts.swift"]),
        .testTarget(name: "CompaneraCoreTests", dependencies: ["CompaneraCore"])
    ]
)
}
