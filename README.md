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
