# Integrated Qwen3.5 and voice iPhone check

Experimental local unsigned IPA: `xtool/Qwen35Integrated-ca6b03f8ae7d-uncommitted-20261117T020910Z.ipa`

- Base Git commit `ca6b03f8ae7d`; source is **uncommitted**. The model information sheet displays the full build ID `ca6b03f8ae7d-uncommitted-20261117T020910Z`.
- IPA **51,852,790 bytes**, SHA-256 `f96d44a18c13e8abadf6e59ea15e54a5acdbb44d298370dd63337c439aff17c0`.
- App bundle file data inside the IPA **51,824,278 bytes**. This is not installed storage use.
- Bundle ID `app.companera.qwen35integrated`. Its container is separate from both the Qwen3.5 text probe and the accepted Qwen2.5 app; both model downloads must be repeated.
- The IPA includes the pinned MLX Swift iPhone backend and shader library, Kokoro runtime code, manifests, and notices. It contains **no Qwen or Kokoro model weights**.

This build combines the refreshed chat, approved Markdown memory, hands-free voice coordinator, Qwen3.5 text inference, and optional Kokoro local TTS. Its model information sheet shows template validation, separate full-file verification and MLX load times, total time to ready, first-text delay, output speed, process peak memory, and thermal state. It is not a migration decision. The [text-only Qwen3.5 probe](QWEN35-INFERENCE-DEVICE-TEST.md) remains available if an isolated inference comparison is needed; its separate app container requires another model download.

## Owner test with iLoader

1. Record iPhone model, iOS build, free storage and IPA hash. Install with iLoader. Open the model information sheet and confirm the displayed build ID. If installation fails, report the exact iLoader error.
2. On Wi-Fi, tap **Descargar modelo Qwen3.5 (2,02 GB)**. The six pinned files total **2,020,105,267 bytes** and are SHA-256 verified on the phone before MLX loading. Report progress, time to ready, storage use, and any error. If an installed file fails verification, the app offers a verified redownload. The download is distinct from the text probe's container.
3. Send the Spanish difficult-day, correction and approved-note prompts from the [text probe instructions](QWEN35-INFERENCE-DEVICE-TEST.md). Test memory proposal approval and rejection, new conversation, long Markdown, Stop, and language switching. Record full replies and the model information sheet's verification time, MLX load time, ready time, first-text delay, output speed, peak memory and thermal state. These are process readings, not installed storage measurements. Note any crash.
4. Install Kokoro from the menu if testing the optional local voice. Its pinned files total **334,489,413 bytes** and are verified after download. In airplane mode, test Spanish and English speech, then the Apple voice fallback if Kokoro fails. Record first speech delay, pronunciation, memory and thermal behavior.
5. With airplane mode still enabled, complete **ten consecutive hands-free turns in Spanish and ten in English**. Include natural pauses, corrections, empty input, mute/unmute, interrupt during playback, and End/background during listening, generation and speaking. Check for duplicate sends, repeated greetings, self-transcription, microphone activity after exit, route loss, crash and stale playback. Record any `.ips` crash report.
6. Reopen the app offline and verify both downloaded models remain usable. Check a small-screen layout if available, keyboard transitions, large text, VoiceOver, light/dark appearance, Reduce Motion, and the approved-memory flow. Compare model and combined voice quality with Qwen2.5 using the same questions.

## Results to send back

Copy the fields below into your report. If a step fails, stop there and include the exact visible error; the remaining fields can wait until that failure is fixed.

```text
Build ID shown in the app:
iPhone model / iOS build / free storage before and after:
iLoader installation: passed or exact error
Qwen download and verification: passed or exact stage/error
Template: validated or failed
First load: verification ___ s; MLX load ___ s; ready ___ s
Offline relaunch 1: verification ___ s; MLX load ___ s; ready ___ s
Offline relaunch 2: verification ___ s; MLX load ___ s; ready ___ s
Spanish: full replies to difficult day / correction / approved note
English: full replies to difficult day / correction / approved note
First text ___ s; output ___ tokens/s; peak memory ___ MiB; thermal state ___
Kokoro download: passed or exact error; offline Spanish/English playback:
Hands-free turns: Spanish ___/10; English ___/10; pauses/interruptions/mute/End:
Any duplicate send, self-transcription, repeated greeting, route loss or crash:
Accessibility, appearance, keyboard and memory approval/rejection:
Qwen2.5 comparison on the same prompts:
```

Device acceptance, memory and thermal measurements, and the final model switch remain pending. This artifact was built locally with Swift 6.4 and xtool; no GitHub Actions run or commit was used.
