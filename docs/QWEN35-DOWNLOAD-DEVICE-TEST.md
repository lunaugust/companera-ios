# Qwen3.5 download-only iPhone check

Local unsigned IPA: `xtool/Qwen35DownloadCheck-ca6b03f8ae7d-uncommitted-20261113T162341Z.ipa`

- Base Git commit: `ca6b03f8ae7d`; source is **uncommitted** and the build ID is shown in the app.
- IPA size: **403,502 bytes**; SHA-256: `1af890f6591705ef0a1254cb4c09cfe132ac7c840ae2eebcf3bcb22c50bbd5c3`.
- Bundle ID: `app.companera.qwen35downloadcheck`, separate from the current Compañera app.
- Its app container is also separate from the later inference diagnostic, so a future inference IPA will need its own model download. This check tests the identical installer code without replacing an existing diagnostic installation.
- The IPA contains source/runtime license notices and **no model weights**. The app uses the same pinned six-file model store as the full Qwen3.5 diagnostic. It cannot generate replies.

## Owner test with iLoader

1. Record iPhone model, iOS build, the app's displayed estimated free storage, and its build ID. Install the IPA using iLoader. Leave at least several GB free for the 2,020,105,267-byte download and temporary transfer file.
2. On Wi-Fi, tap **Descargar y verificar**. Record the displayed download/verification time and whether the final status says **Modelo completo y verificado en este iPhone**. If it fails, record the exact status text.
3. If possible, interrupt the connection partway through, reconnect, and tap the button again. Record whether it resumes or restarts and whether verification eventually succeeds. A system-provided URLSession resume blob is reused when available; an expired blob may restart that file. Verified completed files are reused.
4. After a successful download, enable airplane mode, close and reopen the app, and wait for verification. Record whether it still says **Modelo completo y verificado en este iPhone**, the displayed local verification time, and remaining estimated free storage.
5. Report any crash time and matching `.ips` report. This check establishes download/retry/offline storage behavior only; bilingual inference, load memory, thermal behavior, and voice still require the MLX diagnostic and integrated app.

No GitHub Actions run or commit was used to create this artifact.
