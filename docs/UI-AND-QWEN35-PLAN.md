# Compañera UI refresh and Qwen3.5 2B migration

Implementation plan — started November 11, 2026. The owner reported a successful integrated iPhone test on November 17 and authorized release; quantitative readings remain unrecorded. Current evidence and remaining work are tracked in [execution status](UI-AND-QWEN35-EXECUTION.md).

## Direction and scope

Use the supplied Locally screenshots as references for spacious chat, restrained controls, and an immersive voice experience. Give Compañera its own identity through warm charcoal, sage accents, a smaller app-led header, and a soft voice halo. The owner selected **hands-free conversation**: listen → detect the end of a turn → respond aloud → listen again.

Target Qwen/Qwen3.5-2B as the replacement for the bundled Qwen2.5 1.5B Instruct model. Download pinned and checksummed model files from Hugging Face after installation; keep inference on-device, approved Markdown memory, Spanish Rioplatense/English, and ephemeral conversation history. Treat model feasibility and voice reliability as release gates.

## Screens and interactions

| Area | Proposed design | Behavior |
| --- | --- | --- |
| Appearance | Charcoal canvas, warm off-white text, muted sage actions; coordinated light palette | Default to dark for the new experience; offer System / Light / Dark in settings. Respect Dynamic Type, Increase Contrast, and Reduce Motion. |
| Header | Compact rounded-square menu button; centered “Compañera” with smaller model/status subtitle; new conversation action | Menu opens memory, language, voice, and appearance. Model subtitle opens model information and preparation state. No model picker until multiple models are actually supported. |
| Chat | Right-aligned muted user bubbles; full-width assistant prose without cards | Render paragraphs, emphasis, lists, links, and code legibly. Keep selection and put Copy / Read aloud / Propose memory in a discreet message action menu. |
| Composer | One rounded inset surface with expandable text input and sage primary action | Empty draft shows the voice action; a typed draft shows Send. Keep voice accessible from the composer menu. During generation, show Stop. No decorative attachment action without a supported purpose. |
| Welcome | Small sage mark, “Estoy acá. ¿Cómo venís hoy?”, two or three optional conversation starters | Starter selection fills an editable draft. Keep the conversation-not-saved explanation brief. |
| Voice | Full-screen charcoal view; soft sage halo; clear state label; short live transcript | Persistent Mute and End controls, plus transcript visibility toggle. While speaking, offer “Interrumpir” to stop playback and listen. |
| Model preparation | Dedicated preparation state with honest stage labels, retry, and access to settings | Show progress percentages only when measured. Enable conversation after model readiness. Replace the old model’s 20-minute estimate with measurements from the new model. |

Suggested initial tokens: canvas `#101311`, surface `#202622`, primary text `#F1F3EE`, secondary text `#AAB5AC`, accent `#A8CFB4`, accent foreground `#102016`. Validate contrast in rendered screens before finalizing. Use 18–20 pt horizontal margins, 17–18 pt chat body text with comfortable line spacing, 20–24 pt message separation, and at least 44 pt touch targets. Keep borders and blur subtle.

The voice centerpiece is a diffuse halo with a small central light, distinct from the reference’s solid blue sphere. Labels such as “Te escucho”, “Preparando respuesta”, “Hablando”, and “Micrófono pausado” communicate state independently of animation or color. Animation follows measured audio level when available; otherwise use a restrained state animation, never simulated microphone activity. Reduce Motion uses static state changes.

Use a safe-area composer that follows the keyboard. Auto-scroll only while the reader is near the bottom; show a return-to-latest action when they scroll back. Stream text without jumping layout. Localize all labels, including errors and empty states.

New conversation clears the current transient thread after confirmation when it contains messages or a draft. It stops recording, playback, and generation first, and retains approved memory. Do not add a conversation-history sidebar: transcripts are not persisted.

## Hands-free voice behavior

1. Enter voice mode deliberately. Preserve any typed draft separately. Resolve microphone permission, speech assets, locale support, and model readiness before listening. An unsent draft stays available when returning to chat.
2. Listen and display the current transcript. Add end-of-turn detection from audio activity plus recognition finalization; an individual finalized segment must not immediately send a turn. Start with a tunable silence interval around 1.2 seconds and validate with natural Spanish and English pauses. Ignore silence-only turns and retain a manual finish-turn action.
3. Finish recognition and release the capture session before generation/playback. Submit each accepted voice turn once through the same typed request/history path as text chat. Put the transcript and reply in the current ephemeral thread.
4. Generate with cancellation and a bounded output budget. Start with complete-reply speech playback to simplify reliable turn transitions; measure the resulting delay before considering sentence-by-sentence playback.
5. On speech completion, resume listening only if the voice session is still active and unmuted. Do not record the synthesizer’s own output. Initial scope uses alternating capture/playback with tap-to-interrupt; simultaneous listening and automatic spoken interruption require a separate echo-cancellation/device validation effort.
6. Mute pauses capture and prevents automatic re-listening; an in-flight reply may finish. Unmute returns to listening when playback is idle. End stops capture, synthesis, and generation, invalidates pending callbacks, and returns to chat. Backgrounding or audio interruption pauses the session; require explicit resume on return.
7. Permission denial, unavailable assets/voice, route loss, and model failure offer retry or typing. Retain usable recognized text for recovery. Never resume recording after leaving voice mode or let a stale completion send another turn.

Implement an explicit voice session state machine: preparing, listening, finishing turn, generating, speaking, muted, interrupted, failed, and ended. Separate session intent (active/muted) from service activity. Use a session identifier and generation task ownership to reject stale callbacks and duplicate sends.

Extend `SpeechInput` events with audio activity/end-of-turn signals and `SpeechOutput` with completion, cancellation, and failure events. The current output contract returns only a Boolean, so it cannot drive the hands-free loop. Keep audio-tap processing outside the main actor and publish throttled level/state updates to UI. Preserve the existing serialized recording cleanup and microphone regression coverage.

## Model migration

### Verified findings and remaining uncertainty

- The adapter, probe, export workflow, artifact paths, and measurement script are specific to Qwen2.5 and a pinned Core AI runtime. A resource-name replacement is insufficient.
- The official [Qwen3.5-2B model card](https://huggingface.co/Qwen/Qwen3.5-2B) describes a hybrid Gated DeltaNet/attention architecture and a vision encoder. Use its conversational checkpoint for text chat initially; image input is outside this refresh.
- [MLX Swift releases](https://github.com/ml-explore/mlx-swift-lm/releases) document Qwen3.5 text support and subsequent correctness fixes. This is a credible runtime candidate, not proof that our selected weights will meet iPhone 15 Pro requirements.
- [Apple’s Core AI repository](https://github.com/apple/coreai-models) provides export recipes and runtime utilities, but compatibility of our pinned export/runtime path with Qwen3.5 has not been established in this planning pass.

### Feasibility sequence

1. Check whether a maintained Core AI recipe **and Swift runtime** support the complete Qwen3.5 text architecture on iOS. If they do, probe that path first. Otherwise, use a pinned MLX Swift version and a compatible quantized text checkpoint/conversion behind the existing `ChatModel` interface. The earlier 4-bit local candidate gave weak Spanish sample answers; the current 8-bit candidate requires iPhone validation. Prefer this supported runtime route over authoring a custom Core AI architecture for the UI refresh.
2. Record exact source and quantized model revisions, tokenizer/chat-template versions, runtime revision, checksums, licenses, and conversion instructions. Verify text-only conversion properly omits unused vision weights and remains compatible; do not strip checkpoint files blindly.
3. Use the model’s chat template with system instructions, approved reference notes, completed exchanges, and the latest message exactly once. Start with thinking disabled through the supported template option; verify the rendered prompt. Do not rely on `/nothink` as an instruction. Keep reasoning delimiters and non-answer output out of chat and speech.
4. Start with an app context budget of 4,096 tokens and 512 output tokens. Validate model-specific tokenization and role overhead; prefer exact tokenizer accounting when provided by the runtime. Preserve the latest question and remove oldest complete exchanges before reducing note excerpts. The model’s advertised context is not an iPhone memory budget.
5. Measure model resources, installed app and IPA sizes, first launch and subsequent load, first-answer latency, output speed, peak process memory, and thermal behavior on the owner’s iPhone 15 Pro. Compare bilingual follow-ups and memory adherence against the existing model. Test airplane mode and combined model/speech use.
6. Record exact downloaded model, app, and IPA sizes. The owner removed the 1 GiB resource limit on November 12, 2026, so size alone no longer rejects the 2B candidate. Still measure storage use and device performance before replacing the shipping model.
7. After the candidate passes, update adapter loading, model metadata, device/probe projects, pinned download manifest, licenses, and artifact references together. Verify downloaded files before loading and provide retry and offline-ready states. The final IPA should not bundle either full model.

The official model card notes possible thinking loops for the 2B variant. Non-thinking mode, generation cancellation, and bounded outputs suit this conversational use case; validate actual response quality and latency instead of assuming an improvement from parameter count.

## Implementation order and affected code

1. **Model probe:** resolve runtime and checkpoint, produce a reproducible candidate, measure on iPhone. Reuse `ModelProbeView.swift` as diagnostics. Update the local build scripts, relevant Xcode projects, and `scripts/measure_model.py` as required by the selected runtime. Preserve the known-good build as a rollback reference. Do not consume more GitHub Actions minutes.
2. **Chat redesign:** split `ChatView.swift` into header, message, composer, model-status, and menu views; introduce shared semantic colors and spacing. Coordinate `MemoryView.swift` appearance. Add real generation cancellation, model readiness, safe new-conversation behavior, and user-controlled scrolling to `ChatController.swift`.
3. **Voice conversation:** add `VoiceConversationView` and a session coordinator, extend `SpeechContracts.swift`, `SpeechRecognitionService.swift`, and `SpeechSynthesisService.swift`, then wire the shared chat request path. Register new files in all relevant Xcode targets and preserve portable test boundaries in `Package.swift`.
4. **Integration and acceptance:** switch the default model only after feasibility passes; download it after app installation, build the integrated candidate locally, and complete device checks. Update README, TASKS, and device acceptance evidence with actual results. Existing T7 remains pending until device verification.

The chat layout can be implemented while the model probe is being evaluated. Hands-free acceptance must use the chosen model and real speech services together.

## Acceptance criteria

- Chat and voice resemble the reference’s simplicity while retaining the distinct Compañera title, sage palette, halo, and compact controls.
- Small iPhone layouts, keyboard transitions, long Markdown replies, large accessibility text, VoiceOver, light/dark themes, and reduced motion remain usable. Memory proposals still require explicit approval.
- Unit tests cover one-send-per-voice-turn, speech completion restarting capture only when active, mute/end/background cancellation, interrupted playback, failed startup, and stale event rejection. Preserve existing context and microphone tests.
- Complete ten consecutive hands-free turns in each language, including long pauses, corrections, empty input, interruption, and stopping during each state. No crash, repeated greeting reset, duplicate sends, self-transcription, or microphone activity after exit.
- Run portable Swift tests and local unsigned iPhone builds. Validate real inference, audio routes, asset installation, airplane mode after download, memory, and thermal behavior on iPhone; this Linux workspace cannot establish device results.
- Deliver a commit-labeled IPA and measured comparison before declaring the model migration or device acceptance complete.

## Decisions

- Confirmed: hands-free conversation and Qwen3.5 2B as the target model.
- Proposed defaults: charcoal/sage UI, dark initial appearance with theme preference, text-only model use, non-thinking generation, alternating microphone/playback, and tap-to-interrupt.
- Evidence still needed: selected runtime/checkpoint compatibility, iPhone performance, downloaded-model recovery, and integrated voice reliability. The optional Kokoro on-device TTS path is implemented locally; Spanish and English pronunciation, memory use, and interruption behavior still need iPhone validation.
