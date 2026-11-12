# Implementation Tasks

Workstreams for the native iOS rebuild. Tasks marked **blocked** depend on a Mac with Xcode 27 and a supported iPhone; this Linux workspace cannot build or run the app locally. The connected GitHub Xcode runner can compile and export on macOS.

## Phase 0 — Feasibility gate

- [x] **T0 — Validate the bundled model on device** (sequential gate)
  - On macOS 27/Xcode 27, export Qwen2.5 1.5B Instruct for iOS with 4-bit palettized weights.
  - Measure exported resources and the built app; keep model resources at or under about 1 GB.
  - On an iPhone 15 Pro or newer, record cold-load time, first-token latency, peak memory, generation speed, and Spanish Rioplatense/English conversation quality.
  - Confirm text chat works in airplane mode. If the size or quality target fails, stop and ask the product owner before changing model or size constraints.
  - Status: passed on the owner's iPhone 15 Pro. Apple's iOS group-8 4-bit export is **916,580,279 bytes (0.854 GiB)**, within the 1 GiB gate. The built `.app` is about **904 MiB** and unsigned IPA about **753 MiB**. Screenshots show English and Spanish text replies in airplane mode, **1,219.53 s first-launch load**, **5.29–5.55 s relaunch load**, **0.11–0.12 s first text**, **47.6–48.1 output tokens/s**, and **1,659 MiB peak process memory**. The owner judged bilingual quality good enough to continue. The first-launch specialization delay needs a clear setup experience in v1.

## Phase 1 — Independent services (parallel)

- [x] **T1 — Scaffold the new SwiftUI app**
  - Create the iOS 27+ Xcode project, app entry point, placeholder native chat screen, and setup README.
  - Status: scaffold created; the connected Xcode 27 simulator build passes, and the welcome screen opens on the owner's iPhone 15 Pro.
- [x] **T2 — Configure cloud simulator builds**
  - Add a shared Xcode scheme and GitHub Actions workflow using an Xcode 27 macOS runner; build without signing for the iOS Simulator on pushes, pull requests, or manual dispatch.
  - Status: the GitHub workflow has passed an Xcode 27 simulator build.
- [x] **T3 — Implement local memory and Markdown exchange**
  - Persist only the three allowlisted notes in Application Support.
  - Add import/export preview data for `Perfil.md`, `Intereses.md`, and `Objetivos.md`; replace only after explicit confirmation.
  - Add an approval-gated operation for saving a model-proposed memory; never persist chat transcripts.
  - Status: source implemented, added to the Xcode target, and compiled by the simulator workflow; device behavior remains unverified.
- [x] **T4 — Implement native voice services**
  - Resolve `es-AR` and `en-US` support at runtime; offer installation of missing Apple speech assets with progress.
  - Expose recording/transcription events and typed fallback when permissions, locale, or assets are unavailable.
  - Use `AVSpeechSynthesizer` with runtime voice discovery; do not assume voice names or genders.
  - Status: source implemented, added to the Xcode target, and compiled by the simulator workflow; runtime API behavior remains unverified.

## Phase 2 — Model and chat (after T0)

- [x] **T5 — Add the Core AI model adapter**
  - Bundle the validated model resources and required attribution/license notices.
  - Expose streaming response generation through an app-owned model interface; keep model loading and errors out of SwiftUI.
  - Status: the app-owned adapter streams responses from the validated bundled export. The Xcode 27 iPhone build and unsigned IPA packaging pass. The separate T0 probe remains available for diagnostics.
- [x] **T6 — Connect the native chat experience**
  - Replace the placeholder screen with a fresh native design for streaming bilingual chat, voice controls, model status, and editable memory approval cards.
  - Keep chat session state in memory only; include approved local notes as model context.
  - Status: native chat, bilingual prompts, speech controls, local model status, memory approval, and confirmed Markdown import/export are connected. Xcode 27 simulator and iPhone builds pass. Device behavior remains to be checked in T7.

## Phase 3 — Device acceptance (after T3–T6)

- [ ] **T7 — Verify and prepare personal installation**
  - Build with Xcode 27, install on a supported iPhone, and validate offline chat, memory import/export, voice permissions/assets/playback, and typed fallback.
  - Record model size and device performance; resolve issues before personal signing/installation.
  - Preliminary status: the owner installed commit `8bdd26933ad2ac0bb71ba4aa8401ea9673817423` and reported it works in English and Spanish. The detailed acceptance matrix remains pending.

## UI refresh and Qwen3.5 migration

- [ ] Complete [the UI and Qwen3.5 plan](docs/UI-AND-QWEN35-PLAN.md), including accessibility, localization and device review.
- [ ] Validate ten consecutive hands-free turns in each language, including interruption, empty input, mute, backgrounding, and stopping in each state. The initial coordinator and native service integration build and pass portable tests; real-device behavior remains unverified.
- [ ] Measure and evaluate the separately built Qwen3.5 2B diagnostic. The current text-only candidate exceeds the 1 GiB limit; its prompt and iPhone behavior remain unverified. See [probe evidence](docs/QWEN35-PROBE.md). Keep Qwen2.5 as the shipping model until all gates pass and any size-budget decision is explicit.
- [ ] Deliver an accepted, commit-labeled IPA and measured comparison; do not mark T7 complete on CI evidence alone.

## Environment limitation

The current workspace host is Linux and has no `xcodebuild`, Swift compiler, or Xcode. The connected GitHub Xcode runner handles build, export, and simulator checks. On-device acceptance still requires the owner's iPhone.
