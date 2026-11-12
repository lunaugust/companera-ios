# UI and Qwen3.5 execution status

The shipping adapter remains Qwen2.5. The 1 GiB model resource gate and device acceptance requirements in UI-AND-QWEN35-PLAN.md remain in force.

The chat refresh introduces a dark-by-default appearance preference, compact controls, editable starters, message selection, a memory proposal action, a model status dialog, a stop action, and a confirmed transient-thread reset. A full-screen voice experience now connects the state machine, audio-level silence detection, the shared chat request path, and speech completion callbacks. It offers manual finish, mute, interrupt, retry, and explicit resume after backgrounding. The portable tests, simulator build, and current-model iPhone build passed in GitHub Actions at commit `d842c6b07327de3c654e4a2e8358fa30e0dc8080`. Device validation remains pending; route handling, bilingual localization, accessibility and voice reliability still need review. English localization is incomplete, including service errors and memory screens. Accessibility, contrast, keyboard behavior and scrolling require simulator and device review.

Runtime research: Apple's published model list documents Qwen2.5 and Qwen3 recipes, while its Qwen3.5 support request remains open. MLX Swift LM's releases document Qwen3.5 text support and subsequent fixes. This makes MLX a candidate, not a validated selection. The separate candidate and runtime are pinned for the diagnostic; the model files passed checksum verification, the resource exceeds 1 GiB, and an iPhone diagnostic IPA built. Conversion provenance, rendered prompt, response quality and device performance remain unverified. Do not replace the shipping model on this evidence. See `QWEN35-PROBE.md`.

Sources: https://github.com/apple/coreai-models/blob/main/models/README.md ; https://github.com/apple/coreai-models/issues/56 ; https://github.com/ml-explore/mlx-swift-lm/releases

The execution environment has neither Swift nor Xcode and has no iPhone attached. Swift tests, simulator builds, device measurements, speech acceptance, and a commit-labeled IPA remain outstanding. Run the existing iOS build workflow and complete the device acceptance steps before release.
