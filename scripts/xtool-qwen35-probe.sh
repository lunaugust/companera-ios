#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"
export COMPANERA_XTOOL_QWEN35_PROBE_BUILD=1

if ! command -v xtool >/dev/null || ! command -v swift >/dev/null; then
    echo "Install xtool and Swift before running this script." >&2
    exit 1
fi
if ! swift sdk list | grep -qx darwin; then
    echo "Install the Darwin SDK with: xtool sdk install /path/to/Xcode.xip" >&2
    exit 1
fi

# The official MLX Swift 0.32.3 iPhone framework contains its Metal shaders.
# The app and all remaining Swift code still compile locally with xtool.
release_url="https://github.com/ml-explore/mlx-swift/releases/download/0.32.3/Cmlx.xcframework.zip"
release_sha="731dbfeebcba686e8c8face9c967eaa127e8c4d8611b5601d5d54f8f1fb4aa78"
release_commit="19601207e9a0de51e03ee6ec0c3c5f3784275075"
archive="$repo/.build/Cmlx-0.32.3.xcframework.zip"
binary_root="$repo/.build/qwen35-mlx-binary"
build="$repo/.build/qwen35-probe-local"
build_id="$(git -C "$repo" rev-parse --short=12 HEAD)-uncommitted-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$repo/.build" "$build" "$repo/xtool"

if [[ ! -f "$archive" ]]; then
    curl --fail --location --silent --show-error --retry 2 --output "$archive.download" "$release_url"
    mv "$archive.download" "$archive"
fi
echo "$release_sha  $archive" | sha256sum --check --status || {
    echo "The pinned MLX Swift Cmlx archive failed SHA-256 verification." >&2
    exit 1
}

# A verified archive is not enough if a prior extraction in .build was edited.
if [[ -d "$binary_root/Cmlx.xcframework" ]]; then
    python3 - "$archive" "$binary_root/Cmlx.xcframework" <<'PY' || rm -rf "$binary_root/Cmlx.xcframework"
import pathlib
import sys
import zipfile

root = pathlib.Path(sys.argv[2]) / "ios-arm64" / "Cmlx.framework"
with zipfile.ZipFile(sys.argv[1]) as archive:
    for name in ("Cmlx", "default.metallib"):
        upstream = archive.read(f"Cmlx.xcframework/ios-arm64/Cmlx.framework/{name}")
        if (root / name).read_bytes() != upstream:
            raise SystemExit(f"Cached Cmlx {name} differs from the pinned archive")
PY
fi

if [[ ! -f "$binary_root/Cmlx.xcframework/ios-arm64/Cmlx.framework/default.metallib" ]]; then
    mkdir -p "$binary_root"
    unzip -q "$archive" 'Cmlx.xcframework/ios-arm64/Cmlx.framework/*' \
        'Cmlx.xcframework/Info.plist' -d "$binary_root"
    python3 - "$binary_root/Cmlx.xcframework/Info.plist" <<'PY'
import plistlib
import sys

path = sys.argv[1]
with open(path, "rb") as source:
    info = plistlib.load(source)
ios = [item for item in info["AvailableLibraries"] if item["LibraryIdentifier"] == "ios-arm64"]
assert len(ios) == 1
ios[0].pop("DebugSymbolsPath", None)
info["AvailableLibraries"] = ios
with open(path, "wb") as target:
    plistlib.dump(info, target)
PY
fi

ln -sfn "$repo/Companera" "$build/Companera"
ln -sfn "$repo/scripts" "$build/scripts"
rm -f "$build/Package.swift"
cp "$repo/Package.swift" "$build/Package.swift"
python3 - "$repo/scripts/xtool-info.plist" "$build/Info.plist" "$build_id" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
info["CFBundleDisplayName"] = "Qwen3.5 Probe"
info["CompaneraBuildCommit"] = sys.argv[3]
with open(sys.argv[2], "wb") as target:
    plistlib.dump(info, target)
PY
cat > "$build/xtool.yml" <<'YAML'
version: 1
bundleID: app.companera.qwen35probe
product: CompaneraQwen35Probe
skipLSP: true
infoPath: Info.plist
YAML

(
    cd "$build"
    swift package resolve
)
checkout="$build/.build/checkouts/mlx-swift"
if [[ "$(git -C "$checkout" rev-parse HEAD)" != "$release_commit" ]]; then
    echo "The resolved MLX Swift source does not match the Cmlx binary release." >&2
    exit 1
fi
rm -rf "$checkout/Cmlx.xcframework"
cp -a "$binary_root/Cmlx.xcframework" "$checkout/Cmlx.xcframework"
chmod u+w "$checkout/Package.swift"
python3 - "$checkout/Package.swift" <<'PY'
import sys

path = sys.argv[1]
with open(path) as source:
    manifest = source.read()
old = '    targets: [\n        cmlx,\n'
new = '    targets: [\n        .binaryTarget(name: "Cmlx", path: "Cmlx.xcframework"),\n'
if old in manifest:
    manifest = manifest.replace(old, new, 1)
elif new not in manifest:
    raise SystemExit("Pinned MLX Swift manifest has an unexpected Cmlx target")
with open(path, "w") as target:
    target.write(manifest)
PY

# The source-Cmlx build graph cannot be reused after switching to a binary.
rm -rf "$build/.build/out"
(
    cd "$build"
    xtool dev build --ipa "$@"
)
artifact="$repo/xtool/Qwen35Probe-${build_id}.ipa"
cp "$build/xtool/CompaneraQwen35Probe.ipa" "$artifact"
python3 - "$artifact" "$build_id" <<'PY'
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    paths = archive.namelist()
    plist_path = next(path for path in paths if path.endswith(".app/Info.plist"))
    info = plistlib.loads(archive.read(plist_path))
    assert info["CompaneraBuildCommit"] == sys.argv[2]
    assert any(path.endswith("Cmlx.framework/default.metallib") for path in paths)
    assert not any(path.endswith((".safetensors", ".mlirb")) for path in paths)
PY
echo "Local Qwen3.5 inference artifact: $artifact"
sha256sum "$artifact"
