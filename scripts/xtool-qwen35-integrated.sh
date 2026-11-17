#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"
final_build="${COMPANERA_FINAL_BUILD:-0}"
if [[ "$final_build" == 1 ]]; then
    export COMPANERA_XTOOL_BUILD=1
    build_kind="final"
    bundle_id="app.companera.ios"
    display_name="Compañera"
    artifact_prefix="Companera"
else
    export COMPANERA_XTOOL_QWEN35_INTEGRATED_BUILD=1
    build_kind="integrated"
    bundle_id="app.companera.qwen35integrated"
    display_name="Compañera Qwen3.5"
    artifact_prefix="Qwen35Integrated"
fi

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
build="$repo/.build/qwen35-${build_kind}-local"
build_id="$(git -C "$repo" rev-parse --short=12 HEAD)"
if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
    build_id="${build_id}-uncommitted-$(date -u +%Y%m%dT%H%M%SZ)"
fi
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
ln -sfn "$repo/Vendor" "$build/Vendor"
ln -sfn "$repo/docs" "$build/docs"
rm -f "$build/Package.swift"
cp "$repo/Package.swift" "$build/Package.swift"
python3 - "$repo/scripts/xtool-info.plist" "$build/Info.plist" "$build_id" "$display_name" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
info["CFBundleDisplayName"] = sys.argv[4]
info["CompaneraBuildCommit"] = sys.argv[3]
with open(sys.argv[2], "wb") as target:
    plistlib.dump(info, target)
PY
cat > "$build/xtool.yml" <<YAML
version: 1
bundleID: $bundle_id
product: Companera
skipLSP: true
infoPath: Info.plist
resources:
  - docs/kokoro-model-manifest.json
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
artifact="$repo/xtool/${artifact_prefix}-${build_id}.ipa"
cp "$build/xtool/Companera.ipa" "$artifact"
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
echo "Local ${build_kind} Qwen3.5 artifact: $artifact"
sha256sum "$artifact"
