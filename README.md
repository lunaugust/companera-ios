# Compañera for iOS

Native SwiftUI rebuild of the Compañera personal companion app.

## Current state

The Qwen2.5 model feasibility gate passed on an iPhone 15 Pro. The refreshed chat includes an initial hands-free voice loop and three allowlisted memory notes. Xcode 27 simulator and iPhone builds pass; on-device acceptance of the refreshed app remains pending. Qwen3.5 2B is an experimental target and has not passed its size, prompt, or device gates.

The intended v1 is a personal app for iOS 27 or later, initially targeting iPhone 15 Pro or newer. Chat will run locally with a model bundled in the app. Voice will use iOS speech services, and memory will be kept on-device with explicit Markdown import/export.

## Open and run

1. Use a Mac with Xcode 27 or later and an iPhone running iOS 27 or later.
2. Open `CompaneraDevice.xcodeproj` in Xcode for the model-bearing iPhone app. `Companera.xcodeproj` is a simulator compilation target without the model package.
3. Select the **Companera** app target and set your Apple development team under **Signing & Capabilities**.
4. Select a supported iPhone or simulator and run the app.

## Experimental Linux iPhone build with xtool

An unsigned model-bearing IPA has been built on Linux with xtool 1.24.0, Swift 6.4.2, and the Xcode 27.2 SDK. The owner reported that text conversation worked in the v4 xtool candidate after an earlier candidate produced repetitive replies. Voice presentation in v4 showed a black screen until the notification drawer was opened; the owner reported that the presentation change worked in v5. The GitHub Actions Xcode workflows remain the reference for device acceptance.

Install Swift 6.4, [xtool](https://github.com/xtool-org/xtool) and `usbmuxd`, and download Xcode 27.2 from Apple. Install the iOS SDK locally with `xtool sdk install /path/to/Xcode_27.2.xip --slim`; signing into xtool is not needed for an unsigned build. On this workstation Swift and xtool are in `~/.local/bin`.

Place the validated Qwen model directory and its licenses in `Companera/ModelResources`, as in the model-bearing GitHub Actions workflow. Then run `scripts/xtool-build.sh`. This selects the app-specific SwiftPM manifest and asks xtool to build an unsigned IPA in `xtool/`; it refuses to run when the SDK or model is missing. The existing `swift test` command continues to use the portable core package. Model files and build products are ignored by Git.

Inspect and test each xtool-produced IPA on the iPhone before treating it as an installation candidate; an xtool build does not establish that the Xcode build has passed its checks.

## Cloud build

`.github/workflows/ios-build.yml` tests and compiles the app for the iOS Simulator on GitHub-hosted macOS with Xcode 27. It runs once for relevant pull request changes, on relevant pushes to `master`, or manually from **Actions**. Documentation-only changes do not start it. The build does not require signing or an Apple Developer account.

Device IPA builds and simulator screenshots run only when manually started from **Actions**. Choose the desired branch in the workflow's **Run workflow** menu; the resulting artifact corresponds to that selected revision. Run the focused tests locally with `swift test` or use the simulator workflow. Testing model size, Core AI performance, response relevance, and speech behavior still requires a supported physical iPhone.

GitHub shows a manually dispatched workflow only after that workflow file exists on the default branch. Existing artifacts remain available until their retention expires.

The iPhone workflow downloads the validated model export and packages an unsigned IPA. It has no network inference backend. The export workflow has been removed, so the iPhone workflow can run only while its pinned model artifact remains available; a replacement export path is needed after that artifact expires.

The [earlier integrated app IPA](https://github.com/lunaugust/companera-ios/actions/runs/43060688274/artifacts/13874111392) is the original T7 installation candidate. The [refreshed Qwen2.5 candidate](https://github.com/lunaugust/companera-ios/actions/runs/43106055991/artifacts/13893414366) and [Qwen3.5 diagnostic](https://github.com/lunaugust/companera-ios/actions/runs/43106056054/artifacts/13893752878) are preliminary, unaccepted builds installed by the owner with iLoader. The Qwen3.5 diagnostic is oversized and separate from the app. It expires on November 18, 2026. The first launch may take around 20 minutes while Core AI prepares the model; subsequent measured loads were about 5.3–5.6 seconds.

## Structure

- `Companera/CompaneraApp.swift` — SwiftUI application entry point.
- `Companera/Features/Chat/ChatView.swift` — native chat screen.
- `Companera/Features/Chat/ChatController.swift` — ephemeral chat state, voice, and approved memory context.
- `Companera/Features/Chat/OnDeviceModelAdapter.swift` — Core AI model loading and streaming.
- `CompaneraDevice.xcodeproj` — model-bearing iPhone app.
- `CompaneraProbe.xcodeproj` — T0 Qwen2.5 diagnostic app.
- `CompaneraQwen35Probe.xcodeproj` — separate experimental Qwen3.5 diagnostic app; see [probe evidence](docs/QWEN35-PROBE.md).
- `Companera.xcodeproj` — simulator compilation target.

## Model feasibility gate

Before integrating inference, export the candidate Qwen2.5 1.5B Instruct model for iOS with Core AI, then validate the model package size (target: about 1 GB or less), cold-load behavior, and bilingual conversation quality on the target iPhone. Do not silently change the model or size target if it fails this gate.

The owner has installed the unsigned scaffold on an iPhone 15 Pro and confirmed that the welcome screen opens. The earlier **Export iPhone model for feasibility check** workflow used [Apple's Qwen2.5 Core AI recipe](https://github.com/apple/coreai-models/blob/main/models/qwen2/README.md) at a pinned commit, exported the iOS group-8 4-bit variant, and recorded its size in the run summary and `model-size-report` artifact. That workflow has been removed.

The first export succeeded: **916,580,279 bytes (0.854 GiB)**, under the 1 GiB resource target. The separate **Build model probe for iPhone** workflow downloads that validated artifact and packages a diagnostic unsigned IPA from `CompaneraProbe.xcodeproj`. Its screen reports load time, time to first generated text, and output tokens per second. The first probe build passed, with a built `.app` of about **904 MiB** and an unsigned IPA of about **753 MiB**.

The [model probe IPA](https://github.com/lunaugust/companera-ios/actions/runs/43042864546/artifacts/13869283155) passed the device gate on the owner's iPhone 15 Pro. Screenshots show English and Spanish text replies in airplane mode at about 48 output tokens/s and 0.11–0.12 seconds to first generated text. Loading took 1,219.53 seconds on first launch and 5.29–5.55 seconds on subsequent loads. Peak process memory was 1,659 MiB. The owner judged bilingual quality good enough to continue. The first-launch delay needs a clear setup experience in v1. The model probe is for T0 only; it is not the final chat experience.

## Reliability fixes and tests

The November 11 device crash report identifies an actor-isolation assertion in the microphone audio-tap callback. The callback now originates outside the main actor; recording transitions and cleanup are serialized. Chat requests use typed instructions and completed user/assistant exchanges, with the latest question sent once. Context budgeting conservatively bounds Qwen byte-level BPE tokens using UTF-8 bytes and role overhead, reserving 512 of 4,096 tokens for output. This deliberately fits less text than an exact tokenizer would; questions are never silently truncated.

Run `swift test` with Swift 6 on macOS or Linux. Portable tests cover context budgeting, completed history, streaming message IDs, microphone cleanup, and voice session transitions including stale callbacks, mute, interruption and cancellation. macOS also runs an AVFAudio callback regression test on a background queue. These tests use injected model and speech services without downloading or loading a model. CI still builds the real iPhone adapter and simulator app separately.

See [device acceptance and crash diagnosis](docs/DEVICE-ACCEPTANCE.md) for the evidence and pending device checks. New CI artifacts include a commit-named unsigned IPA, matching symbols, and build metadata. The existing installation link and T7 acceptance status remain pending verification of the new candidate on the owner's iPhone.
