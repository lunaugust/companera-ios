# Compañera for iOS

Native SwiftUI rebuild of the Compañera personal companion app.

## Current state

This repository contains the iOS app scaffold, a placeholder chat screen, and compiled but unconnected local memory and voice services. The on-device model is intentionally not included yet: first validate the proposed Core AI model on a supported iPhone and confirm its packaged size, load behavior, and Spanish/English response quality.

The intended v1 is a personal app for iOS 27 or later, initially targeting iPhone 15 Pro or newer. Chat will run locally with a model bundled in the app. Voice will use iOS speech services, and memory will be kept on-device with explicit Markdown import/export.

## Open and run

1. Use a Mac with Xcode 27 or later and an iPhone running iOS 27 or later.
2. Open `Companera.xcodeproj` in Xcode.
3. Select the **Companera** app target and set your Apple development team under **Signing & Capabilities**.
4. Select a supported iPhone or simulator and run the app.

## Cloud build

`.github/workflows/ios-build.yml` compiles the app for the iOS Simulator on GitHub-hosted macOS with Xcode 27. The build does not require signing or an Apple Developer account. It runs on each push or pull request, or manually from the **Actions** tab.

This checks compilation only. Testing model size, Core AI performance, and speech behavior still requires a supported physical iPhone.

The current app surface is a UI scaffold. Its memory and speech services are compiled into the target but are not connected to the screen; there are no model assets or network backend.

## Structure

- `Companera/CompaneraApp.swift` — SwiftUI application entry point.
- `Companera/Features/Chat/ChatView.swift` — placeholder native chat screen.
- `Companera.xcodeproj` — iPhone app target and build settings.

## Model feasibility gate

Before integrating inference, export the candidate Qwen2.5 1.5B Instruct model for iOS with Core AI, then validate the model package size (target: about 1 GB or less), cold-load behavior, and bilingual conversation quality on the target iPhone. Do not silently change the model or size target if it fails this gate.

The owner has installed the unsigned scaffold on an iPhone 15 Pro and confirmed that the welcome screen opens. The next part of T0 runs once when the export workflow is first pushed, and can be rerun with **Export iPhone model for feasibility check** from GitHub Actions. It uses [Apple's Qwen2.5 Core AI recipe](https://github.com/apple/coreai-models/blob/main/models/qwen2/README.md) at a pinned commit, exports the iOS group-8 4-bit variant, and records the exact resource size in the run summary and `model-size-report` artifact. A model artifact is uploaded only when the resources fit the 1 GiB gate. The workflow can take substantial runner time and does not yet produce an installable model-bearing app.

The first export succeeded: **916,580,279 bytes (0.854 GiB)**, under the 1 GiB resource target. The separate **Build model probe for iPhone** workflow downloads that validated artifact and packages a diagnostic unsigned IPA from `CompaneraProbe.xcodeproj`. Its screen reports load time, time to first generated text, and output tokens per second. The first probe build passed, with a built `.app` of about **904 MiB** and an unsigned IPA of about **753 MiB**.

The [first successful probe IPA](https://github.com/lunaugust/companera-ios/actions/runs/43041903768/artifacts/13864978772) was installed on the owner's iPhone 15 Pro. Screenshots show English and Spanish text replies in airplane mode at about 48 output tokens/s and 0.11 seconds to first generated text. Loading took 1,219.53 seconds on first launch and 5.29 seconds after force-quitting and reopening. The owner judged bilingual quality good enough to continue. The [updated probe IPA](https://github.com/lunaugust/companera-ios/actions/runs/43042864546/artifacts/13869283155) also shows process peak memory; that value is the final outstanding T0 measurement. The model probe is for T0 only; it is not the final chat experience.
