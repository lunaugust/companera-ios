# Compañera for iOS

Native SwiftUI rebuild of the Compañera personal companion app.

## Current state

This repository contains the initial iOS app scaffold and a placeholder chat screen. The on-device model is intentionally not included yet: first validate the proposed Core AI model on a supported iPhone and confirm its packaged size, load behavior, and Spanish/English response quality.

The intended v1 is a personal app for iOS 27 or later, initially targeting iPhone 15 Pro or newer. Chat will run locally with a model bundled in the app. Voice will use iOS speech services, and memory will be kept on-device with explicit Markdown import/export.

## Open and run

1. Use a Mac with Xcode 27 or later and an iPhone running iOS 27 or later.
2. Open `Companera.xcodeproj` in Xcode.
3. Select the **Companera** app target and set your Apple development team under **Signing & Capabilities**.
4. Select a supported iPhone or simulator and run the app.

## Cloud build

`.github/workflows/ios-build.yml` compiles the app for the iOS Simulator on GitHub-hosted macOS with Xcode 27. The build does not require signing or an Apple Developer account. Push this repository to GitHub to run the workflow on each push or pull request, or start it manually from the **Actions** tab. The Xcode 27 runner image is currently listed as a public preview.

This checks compilation only. Testing model size, Core AI performance, and speech behavior still requires a supported physical iPhone.

The current project is a UI scaffold only. It has no model assets, speech recognition, speech synthesis, memory import/export, or network backend.

## Structure

- `Companera/CompaneraApp.swift` — SwiftUI application entry point.
- `Companera/Features/Chat/ChatView.swift` — placeholder native chat screen.
- `Companera.xcodeproj` — iPhone app target and build settings.

## Model feasibility gate

Before integrating inference, export the candidate Qwen2.5 1.5B Instruct model for iOS with Core AI, then validate the model package size (target: about 1 GB or less), cold-load behavior, and bilingual conversation quality on the target iPhone. Do not silently change the model or size target if it fails this gate.

The owner has installed the unsigned scaffold on an iPhone 15 Pro and confirmed that the welcome screen opens. The next part of T0 runs once when the export workflow is first pushed, and can be rerun with **Export iPhone model for feasibility check** from GitHub Actions. It uses [Apple's Qwen2.5 Core AI recipe](https://github.com/apple/coreai-models/blob/main/models/qwen2/README.md) at a pinned commit, exports the iOS group-8 4-bit variant, and records the exact resource size in the run summary and `model-size-report` artifact. A model artifact is uploaded only when the resources fit the 1 GiB gate. The workflow can take substantial runner time and does not yet produce an installable model-bearing app.

After the export, T0 still requires a model-bearing iPhone build and on-device measurements: built app size, cold load, first token, peak memory, generation speed, bilingual response quality, and text chat in airplane mode. Installation of the scaffold alone does not satisfy this gate.
