#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"
export COMPANERA_XTOOL_QWEN35_DOWNLOAD_BUILD=1

if ! command -v xtool >/dev/null || ! command -v swift >/dev/null; then
    echo "Install xtool and Swift before running this script." >&2
    exit 1
fi
if ! swift sdk list | grep -qx darwin; then
    echo "Install the Darwin SDK with: xtool sdk install /path/to/Xcode.xip" >&2
    exit 1
fi

build="$repo/.build/qwen35-download-check-local"
build_id="$(git -C "$repo" rev-parse --short=12 HEAD)-uncommitted-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$build" "$repo/xtool"
ln -sfn "$repo/Companera" "$build/Companera"
ln -sfn "$repo/Package.swift" "$build/Package.swift"
python3 - "$repo/scripts/xtool-info.plist" "$build/Info.plist" "$build_id" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
info["CFBundleDisplayName"] = "Qwen3.5 Download Check"
info["CompaneraBuildCommit"] = sys.argv[3]
with open(sys.argv[2], "wb") as target:
    plistlib.dump(info, target)
PY
cat > "$build/xtool.yml" <<'YAML'
version: 1
bundleID: app.companera.qwen35downloadcheck
product: CompaneraQwen35DownloadCheck
skipLSP: true
infoPath: Info.plist
YAML
(
    cd "$build"
    xtool dev build --ipa "$@"
)
artifact="$repo/xtool/Qwen35DownloadCheck-${build_id}.ipa"
cp "$build/xtool/CompaneraQwen35DownloadCheck.ipa" "$artifact"
echo "Local download-check artifact: $artifact"
sha256sum "$artifact"
