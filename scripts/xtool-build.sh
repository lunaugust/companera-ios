#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"
export COMPANERA_XTOOL_BUILD=1

if ! command -v xtool >/dev/null || ! command -v swift >/dev/null; then
    echo "Install xtool and Swift before running this script." >&2
    exit 1
fi
if ! swift sdk list | grep -qx darwin; then
    echo "Install the Darwin SDK with: xtool sdk install /path/to/Xcode.xip" >&2
    exit 1
fi
model=Companera/ModelResources/Companera-Qwen2.5-1.5B-Instruct
if [[ ! -f "$model/Companera-Qwen2.5-1.5B-Instruct.aimodel/main.mlirb" || ! -f "$model/tokenizer/tokenizer.json" ]]; then
    echo "The validated Qwen model is missing from $model." >&2
    exit 1
fi
exec xtool dev build --ipa "$@"
