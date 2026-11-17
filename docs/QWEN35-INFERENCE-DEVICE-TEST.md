# Qwen3.5 inference iPhone check

Local unsigned IPA: `xtool/Qwen35Probe-ca6b03f8ae7d-uncommitted-20261117T013959Z.ipa`

- Base Git commit: `ca6b03f8ae7d`; the source is **uncommitted**. Confirm that the app shows the full build ID `ca6b03f8ae7d-uncommitted-20261117T013959Z`.
- IPA: **48,021,207 bytes**; SHA-256: `f8a323a3a8cd74e10d2f66782c86e2e21ec1270972093f51aec408bd87191521`.
- App bundle file data inside the IPA: **47,991,839 bytes**. This is not installed storage use.
- Bundle ID: `app.companera.qwen35probe`. It has a separate app container from Compañera and the download-only check, so its model must be downloaded again.
- The IPA includes MLX Swift 0.32.3's official iPhone `Cmlx` framework and Metal shader library. Its pinned release archive SHA-256 is `731dbfeebcba686e8c8face9c967eaa127e8c4d8611b5601d5d54f8f1fb4aa78`; the framework binary and shader file in the IPA were byte-compared with that archive. The IPA contains no model weights and includes the Qwen/MLX/Swift Transformers notices.

## Owner test with iLoader

1. Record iPhone model, iOS build, free storage, and the displayed build ID. Install this IPA with iLoader. If installation fails, report iLoader's exact error; the embedded dynamic framework must be signed by the installer.
2. On Wi-Fi, tap **Descargar modelo**. The app downloads the pinned, 2,020,105,267-byte text-only 8-bit checkpoint after installation and checks six exact file sizes and SHA-256 hashes. Leave several GB of additional free space for temporary transfer data. Report the final status or exact error.
3. Confirm **Plantilla** says `Sin razonamiento; pregunta única` and the model status says `Modelo experimental listo`. Record **Verificación local**, **Carga MLX**, **Tiempo hasta listo**, **Pico de memoria**, and **Estado térmico**. A passing template check alone is not an inference pass.
4. Enable airplane mode, close and reopen the app. Confirm it verifies and loads without a network connection. Record the same times and peak memory. Close and reopen once more for a subsequent-load comparison.
5. In Spanish, ask: `Hoy tuve un día difícil. Escuchame sin dar consejos todavía.` Then ask: `Dije que fue mi hermano, no mi hermana. ¿Qué entendiste?` With the default note `Prefiero tomar té.`, ask: `¿Qué bebida prefiero?` Record each full reply, first-text time, tokens/s, peak memory, and thermal state. Check that replies use **vos**, retain the correction, use the note as information, and show no reasoning markup or loop.
6. Switch to **English**, which resets the diagnostic conversation. Ask: `I had a difficult day. Please listen without giving advice yet.` Then: `I said it was my brother, not my sister. What did you understand?` Change the note to `I prefer tea.` and ask: `What drink do I prefer?` Record the same measurements and replies.
7. Continue for several turns in both languages, including a long question and **Detener** during generation. Compare answers with the current Qwen2.5 app using the same prompts. Report any crash time and matching `.ips` report, memory warning, thermal warning, empty answer, or repeated greeting.

This check measures Qwen3.5 text inference only. The shipping model stays Qwen2.5 until the owner reports model quality, load, memory and thermal results and the integrated hands-free voice gate passes. No GitHub Actions run or commit was used for this artifact.
