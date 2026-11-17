# Kokoro runtime source

This is an unmodified source-only slice of `soniqo/speech-swift` at commit
`468db5f29e1304a140e3b8d9bb9ec8f2162c13bc`: `Sources/AudioCommon`,
`Sources/KokoroTTS`, their Kokoro resources, and the Apache-2.0 license.
The local package manifest exposes only the CoreML Kokoro target and its Hub
utility dependency. This avoids unrelated toolkit package pins that conflict
with the app's Core AI runtime. Update by comparing against the pinned upstream
revision, then re-run the local iPhone build and device voice checks.
