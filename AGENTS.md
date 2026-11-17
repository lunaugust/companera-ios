# Project workflow

- This workspace is Linux. Run Swift tests and unsigned iPhone builds locally with Swift 6.4 and xtool. Do not use GitHub Actions for this plan; the owner reported that the account's included Actions minutes are exhausted. Xcode-only and device checks remain pending where local tools cannot run them.
- The owner installs the generated IPA on their iPhone using iLoader. Device acceptance and measurements still require the owner to run the app and report results; provide the relevant commit-labeled artifact and concrete test steps when needed.
- For the UI and Qwen3.5 plan, commit and push only after the work is finished, as the owner requested. Do not treat an incomplete implementation or unverified device acceptance as finished.
- The owner removed the 1 GiB model resource limit for Qwen3.5. Report exact model, app, and IPA sizes, but do not reject a candidate only for exceeding 1 GiB. Keep runtime and device acceptance gates.
- Qwen3.5 model weights should be downloaded after installation from a pinned, trusted source and verified on the iPhone; do not package them in the diagnostic or final IPA.
- Use Git commands for repository operations; the owner prefers them over GitHub CLI.
