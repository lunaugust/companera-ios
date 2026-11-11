# Implementation Tasks

Workstreams for the native iOS rebuild. Tasks marked **blocked** depend on a Mac with Xcode 27 and a supported iPhone; the current Linux environment cannot build or run the app.

## Phase 0 — Feasibility gate

- [ ] **T0 — Validate the bundled model on device** (sequential gate)
  - On macOS 27/Xcode 27, export Qwen2.5 1.5B Instruct for iOS with 4-bit palettized weights.
  - Measure exported resources and the built app; keep model resources at or under about 1 GB.
  - On an iPhone 15 Pro or newer, record cold-load time, first-token latency, peak memory, generation speed, and Spanish Rioplatense/English conversation quality.
  - Confirm text chat works in airplane mode. If the size or quality target fails, stop and ask the product owner before changing model or size constraints.
  - Status: the scaffold launches on the owner's iPhone 15 Pro. A manual GitHub Actions export now prepares the exact iOS model and measures the exported resources. Built-app size, device performance, quality, and airplane-mode chat still await a model-bearing build and device measurements.

## Phase 1 — Independent services (parallel)

- [x] **T1 — Scaffold the new SwiftUI app**
  - Create the iOS 27+ Xcode project, app entry point, placeholder native chat screen, and setup README.
  - Status: scaffold created; not build-verified because Xcode/Swift are unavailable here.
- [x] **T2 — Configure cloud simulator builds**
  - Add a shared Xcode scheme and GitHub Actions workflow using an Xcode 27 macOS runner; build without signing for the iOS Simulator on pushes, pull requests, or manual dispatch.
  - Status: workflow is ready locally; first run awaits a GitHub remote and push.
- [x] **T3 — Implement local memory and Markdown exchange**
  - Persist only the three allowlisted notes in Application Support.
  - Add import/export preview data for `Perfil.md`, `Intereses.md`, and `Objetivos.md`; replace only after explicit confirmation.
  - Add an approval-gated operation for saving a model-proposed memory; never persist chat transcripts.
  - Status: source implemented and added to the Xcode target; build remains unverified.
- [x] **T4 — Implement native voice services**
  - Resolve `es-AR` and `en-US` support at runtime; offer installation of missing Apple speech assets with progress.
  - Expose recording/transcription events and typed fallback when permissions, locale, or assets are unavailable.
  - Use `AVSpeechSynthesizer` with runtime voice discovery; do not assume voice names or genders.
  - Status: source implemented and added to the Xcode target; build and runtime API behavior remain unverified.

## Phase 2 — Model and chat (after T0)

- [ ] **T5 — Add the Core AI model adapter** (blocked by T0)
  - Bundle the validated model resources and required attribution/license notices.
  - Expose streaming response generation through an app-owned model interface; keep model loading and errors out of SwiftUI.
- [ ] **T6 — Connect the native chat experience** (depends on T3, T4, T5)
  - Replace the placeholder screen with a fresh native design for streaming bilingual chat, voice controls, model status, and editable memory approval cards.
  - Keep chat session state in memory only; include approved local notes as model context.

## Phase 3 — Device acceptance (after T3–T6)

- [ ] **T7 — Verify and prepare personal installation**
  - Build with Xcode 27, install on a supported iPhone, and validate offline chat, memory import/export, voice permissions/assets/playback, and typed fallback.
  - Record model size and device performance; resolve issues before personal signing/installation.

## Environment limitation

The current workspace host is Linux and has no `xcodebuild`, Swift compiler, or Xcode. Source-only work can proceed here; model export, build, simulator checks, and on-device acceptance require a Mac and a supported iPhone.
