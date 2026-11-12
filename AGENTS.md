# Project workflow

- This workspace is Linux; use the repository's GitHub Actions workflows for Swift tests, Xcode builds, and unsigned iPhone IPA artifacts. Check the workflow results and artifacts before asking for access to a Mac or Xcode.
- The owner installs the generated IPA on their iPhone using iLoader. Device acceptance and measurements still require the owner to run the app and report results; provide the relevant commit-labeled artifact and concrete test steps when needed.
- For the UI and Qwen3.5 plan, commit and push only after the work is finished, as the owner requested. Do not treat an incomplete implementation or unverified device acceptance as finished.
- Use Git commands for repository operations; the owner prefers them over GitHub CLI.
