# Microphone crash diagnosis and device acceptance

## Evidence received November 11, 2026

Owner-provided report: `Companera-2026-11-11-140339.ips` (kept outside the repository; contains device identifiers).

- Device OS: iPhone OS 27.2 (24B119).
- Crash time: 14:03:38 -0300.
- App binary UUID: `00fe23a2-5a63-3024-bc79-44a2d238aeb5`.
- Build commit: not encoded in this report; must be correlated with the installed IPA. Version/build fields are empty.
- Termination: EXC_BREAKPOINT / SIGTRAP, SIGNAL namespace, code 5.
- Faulting queue: `RealtimeMessenger.mServiceQueue`.
- Symbolicated stack: `_dispatch_assert_queue_fail` → `dispatch_assert_queue` → `_swift_task_checkIsolatedSwift` → `swift_task_isCurrentExecutorWithFlagsImpl` → `partial apply for closure #2 in SpeechRecognitionSession.start()` → audio callback thunk → `AVAudioNodeTap::TapMessage::RealtimeMessenger_Perform()`.
- Last proven stage: microphone capture reached audio-tap delivery. The original build had no startup-stage instrumentation.

This identifies a Swift actor-isolation assertion in the audio-tap closure created inside a main-actor method. The callback must be created in a nonisolated scope, since AVFAudio invokes it on its service queue. Permission and memory terminations are not the cause shown by this report. Keep the bundled model loaded; there is no evidence here justifying memory-driven unloading.

The implementation now creates the tap and permission callbacks outside the main actor, keeps converter access behind a lock, and delivers errors/UI changes through the main actor. Repeated taps are gated by idle/preparing/recording/stopping states. All session endings share an idempotent cleanup operation, and concurrent callers wait for its completion.

## Preliminary refreshed-app feedback

On November 11, 2026, the owner installed the iPhone candidate from [run 43107130026](https://github.com/lunaugust/companera-ios/actions/runs/43107130026), commit `8bdd26933ad2ac0bb71ba4aa8401ea9673817423`, and reported that it works in both English and Spanish. The specific voice, model, accessibility, and ten-turn scenarios were not individually reported, so this is encouraging smoke-test evidence rather than completion of the acceptance matrix below.

## Build identification and diagnostics

The iPhone CI artifact includes a commit-named unsigned IPA, build-info.txt, and a matching dSYM archive. The built Info.plist includes CompaneraBuildCommit and a CI build number. Microphone logs use subsystem `app.companera.ios`, category `Microphone`, and record startup/cleanup stages with the commit and OS version; no speech or chat content is logged.

For another failure, note its time and export the matching Companera or JetsamEvent `.ips` report from Settings → Privacy & Security → Analytics & Improvements → Analytics Data. Include the IPA/build identifier. With a connected Mac, use Console to capture the Microphone category for the last stage. Symbolicate unresolved application frames using the dSYM whose UUID matches the report.

## Acceptance matrix (pending physical iPhone)

Record the tested commit, iPhone model, OS build, asset state, result, and any report for each row. Compilation and mocked service tests do not establish speech quality or device acceptance.

| Scenario | Required result | Status |
| --- | --- | --- |
| Deny microphone permission | Clear error; typing and Send still work | Pending |
| Missing speech assets, choose typing | Installation offer; no crash; typing works | Pending |
| Install speech assets | Progress; usable transcription | Pending |
| Airplane mode after installation | Local chat and transcription work | Pending |
| Ten consecutive start/stop cycles | No termination or stuck state; usable transcript each time | Pending |
| Rapid duplicate mic taps during startup/stop | Single session; no assertion | Pending |
| Interrupt recording (e.g. incoming call/audio interruption) | Cleanup; editable captured text; subsequent recording works | Pending |
| Background during startup and recording | Cleanup; subsequent recording works | Pending |
| Multiple finalized speech segments and a changing partial | Final segments retained; only current partial replaced | Pending |
| Dictation stop | Draft remains editable; no automatic send | Pending |
| Spanish: Hola → Necesito consejos | Second reply addresses advice, with a relevant clarifying question if needed | Pending |
| English greetings/advice/facts/topic change/follow-up | Relevant latest-message reply, coherent history | Pending |
| Spanish greetings/advice/facts/topic change/follow-up | Relevant reply using requested language | Pending |
| Long question that fits; oversized question | No 500-character cut; oversized input retained with split-message guidance | Pending |
| Memory notes and fresh app session | Approved notes respected; chat remains ephemeral | Pending |
| Hands-free, ten consecutive turns in Spanish and English | One send per turn, relevant reply, speech completion returns to listening; no self-transcription | Pending |
| Long pauses, corrections and empty input | Natural pauses do not split a turn unexpectedly; silence does not submit | Pending |
| Mute, unmute and interrupt during playback | Capture pauses, reply may finish, interruption stops playback and returns to listening | Pending |
| End or background during preparation, capture, generation and playback | Services stop, no stale send or recording after exit; explicit resume on return | Pending |
| Qwen3.5 diagnostic and model comparison | Template check, offline bilingual follow-ups, load, latency, throughput, peak memory and thermal behavior measured | Pending |
| Small screen, accessibility text, VoiceOver, appearance and Reduce Motion | Chat, memory and voice controls remain usable in light and dark modes | Pending |

Do not mark T7 complete or replace the accepted installation link until the owner reports device acceptance. New artifacts are test candidates only.

## Simulator visual review

The [debug-only simulator fixture captures](https://github.com/lunaugust/companera-ios/actions/runs/43138623721/artifacts/13908591950) show welcome and sample chat in dark and light appearances at normal text size. They use a stub model and do not validate inference, accessibility sizes, VoiceOver, keyboard transitions, or physical-device appearance. The capture exposed a faint composer placeholder and literal hyphens for list markers; the subsequent UI revision increases placeholder contrast and displays bullet markers, pending another capture.

The [follow-up capture at `a812024`](https://github.com/lunaugust/companera-ios/actions/runs/43139148829/artifacts/13908104744) shows readable placeholder text in light mode and bullet markers in the sample chat. The configured placeholder/surface contrast is approximately 7.52:1 in dark mode and 5.13:1 in light mode. These normal-size captures do not close the remaining accessibility or device checks.
