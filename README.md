# Compañera for iOS

Native SwiftUI companion app for iOS 27 or later, initially targeting iPhone 15 Pro or newer. The current app uses Qwen3.5 2B for local chat, a hands-free voice loop, optional local Kokoro synthesis, and three explicitly approved Markdown memory notes. Conversation history is ephemeral.

The owner installed the integrated Qwen3.5/Kokoro candidate with iLoader and reported on November 17, 2026 that everything works as expected. Exact device timings, peak memory, thermal readings, and scenario-by-scenario results have not been supplied. See [device acceptance](docs/DEVICE-ACCEPTANCE.md) and the [execution record](docs/UI-AND-QWEN35-EXECUTION.md). The previous Qwen2.5 implementation at commit `ca6b03f` is the known-good rollback reference.

## Build locally

Use Swift 6.4, xtool, and an installed iOS 27.2 SDK on Linux. Run:

```sh
swift test
scripts/xtool-build.sh
```

The script verifies the pinned official MLX Swift iPhone framework, builds the Qwen3.5 app locally, and writes a commit-labeled unsigned IPA under `xtool/`. Install it with iLoader. The IPA includes manifests and license notices, but no Qwen or Kokoro model weights. The app downloads each model after installation from a pinned Hugging Face revision and verifies every file by size and SHA-256 before use. The Qwen3.5 checkpoint is 2,020,105,267 bytes; the optional Kokoro files total 334,489,413 bytes. The owner removed the former 1 GiB resource limit. Downloaded weights and build products are ignored by Git.

`scripts/xtool-qwen35-integrated.sh` builds the separately identified integrated diagnostic. The [integrated device guide](docs/QWEN35-INTEGRATED-DEVICE-TEST.md) describes its checks. Separate [inference](docs/QWEN35-INFERENCE-DEVICE-TEST.md) and [download](docs/QWEN35-DOWNLOAD-DEVICE-TEST.md) diagnostics remain available.

For Xcode, open `CompaneraDevice.xcodeproj` for iPhone or `Companera.xcodeproj` for simulator, select the Companera target, and configure signing. Both projects reference the Qwen3.5 app. Xcode compilation of this release remains unverified on this Linux workspace.

## Repository

- `Companera/Features/Chat/Qwen35ChatModelAdapter.swift` loads and streams Qwen3.5 through MLX Swift.
- `Companera/Features/Chat/Qwen35ModelStore.swift` verifies and stores downloaded model files.
- `Companera/Features/Voice/` contains the speech services and hands-free coordinator.
- `Vendor/KokoroRuntime/` contains pinned source code for optional CoreML speech.
- `docs/UI-AND-QWEN35-PLAN.md` defines the design and acceptance plan.
- `docs/UI-AND-QWEN35-EXECUTION.md` records implementation evidence and limitations.

GitHub Actions are manual-only for this release because the owner's included minutes are exhausted. Pushing and merging do not trigger Actions. Earlier Qwen2.5 device measurements and build history are retained in [TASKS.md](TASKS.md) and the [device record](docs/DEVICE-ACCEPTANCE.md).
