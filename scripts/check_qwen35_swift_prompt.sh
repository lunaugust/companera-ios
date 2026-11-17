#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
variant=legacy4
if [[ "${1:-}" == "--community8" ]]; then variant=community8; shift; fi
candidate="${1:?Usage: check_qwen35_swift_prompt.sh [--community8] <candidate-directory> <template.jinja>}"
official_template="${2:?Usage: check_qwen35_swift_prompt.sh [--community8] <candidate-directory> <template.jinja>}"

check_sha() {
    local expected="$1" file="$2"
    local actual
    actual="$(sha256sum "$file" | cut -d ' ' -f 1)"
    if [[ "$actual" != "$expected" ]]; then
        echo "SHA-256 mismatch: $file" >&2
        exit 1
    fi
}

check_sha 06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523 "$candidate/tokenizer.json"
check_sha 95c557768e6b88a7128befc7bfd3c7de50e5d51af9b8b33a9f4dee0e04f99679 "$candidate/tokenizer_config.json"
if [[ "$variant" == community8 ]]; then
    check_sha 562a3d5264ec78616357528b4f8095de0d398ce0d25d462df978627c9de75bb0 "$candidate/config.json"
    check_sha d233c6e841b70f564703ddeb69fd6cd7bad07bc8f9974a8a47b9cf5b1edaa313 "$candidate/model.safetensors.index.json"
else
    check_sha d803d030f9b3e7a44c3ddf385b73c16b4ddf85e492b4480e4450de3761a7f3a2 "$candidate/config.json"
fi
check_sha 273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80 "$official_template"

build="$repo/.build/qwen35-swift-prompt-check"
mkdir -p "$build/Sources/Qwen35SwiftPromptCheck" "$build/Model"
ln -sfn "$repo/scripts/Qwen35SwiftPromptCheck.swift" "$build/Sources/Qwen35SwiftPromptCheck/main.swift"
ln -sfn "$repo/Companera/Features/Chat/Qwen35ContextBudget.swift" "$build/Sources/Qwen35SwiftPromptCheck/Qwen35ContextBudget.swift"
ln -sfn "$repo/Companera/Features/Chat/CompanionPrompt.swift" "$build/Sources/Qwen35SwiftPromptCheck/CompanionPrompt.swift"
ln -sfn "$(realpath "$candidate/tokenizer.json")" "$build/Model/tokenizer.json"
ln -sfn "$(realpath "$candidate/tokenizer_config.json")" "$build/Model/tokenizer_config.json"
ln -sfn "$(realpath "$candidate/config.json")" "$build/Model/config.json"
ln -sfn "$(realpath "$official_template")" "$build/Model/chat_template.jinja"
cat > "$build/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Qwen35SwiftPromptCheck",
    products: [.executable(name: "Qwen35SwiftPromptCheck", targets: ["Qwen35SwiftPromptCheck"])],
    dependencies: [.package(url: "https://github.com/huggingface/swift-transformers.git", revision: "b38443e44d93eca770f2eb68e2a4d0fa100f9aa2")],
    targets: [.executableTarget(name: "Qwen35SwiftPromptCheck", dependencies: [.product(name: "Tokenizers", package: "swift-transformers")])]
)
SWIFT
swift run --package-path "$build" -c release Qwen35SwiftPromptCheck "$build/Model"
