// swift-tools-version: 5.10
import PackageDescription

// Source-only slice of speech-swift revision 468db5f29e1304a140e3b8d9bb9ec8f2162c13bc.
let package = Package(
    name: "KokoroRuntime",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "KokoroTTS", targets: ["KokoroTTS"])],
    dependencies: [
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.6")
    ],
    targets: [
        .target(name: "AudioCommon", dependencies: [.product(name: "Hub", package: "swift-transformers")]),
        .target(name: "KokoroTTS", dependencies: ["AudioCommon"], resources: [.process("Resources")])
    ]
)
