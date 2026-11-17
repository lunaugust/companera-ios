#!/usr/bin/env python3
"""Download or verify the exact English/Spanish Kokoro CoreML asset set.

The manifest is versioned with the app. This command never accepts a mutable
model branch or an unverified file as an installed candidate.
"""
import argparse
import hashlib
import json
import pathlib
import urllib.request

MANIFEST = pathlib.Path(__file__).resolve().parent.parent / "docs/kokoro-model-manifest.json"
EXPECTED_REPOSITORY = "aufklarer/Kokoro-82M-CoreML"
EXPECTED_REVISION = "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4"


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def safe_path(root, name):
    parts = pathlib.PurePosixPath(name).parts
    if not parts or name.startswith("/") or any(part in ("", ".", "..") for part in parts):
        raise ValueError(f"unsafe manifest path: {name}")
    return root.joinpath(*parts)


def verified(path, item):
    return path.is_file() and path.stat().st_size == item["bytes"] and checksum(path) == item["sha256"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--local", type=pathlib.Path, help="verify existing files without network access")
    mode.add_argument("--download", type=pathlib.Path, help="download missing or mismatched files, then verify")
    args = parser.parse_args()
    manifest = json.loads(MANIFEST.read_text())
    if manifest["repository"] != EXPECTED_REPOSITORY or manifest["revision"] != EXPECTED_REVISION:
        raise SystemExit("Unexpected Kokoro source revision")
    files = manifest["files"]
    if len(files) != 20 or sum(item["bytes"] for item in files) != manifest["total_bytes"]:
        raise SystemExit("Invalid Kokoro manifest totals")
    directory = args.local or args.download
    errors = []
    for item in files:
        path = safe_path(directory, item["path"])
        if args.download and not verified(path, item):
            path.parent.mkdir(parents=True, exist_ok=True)
            temporary = path.with_name(path.name + ".partial")
            url = f"https://huggingface.co/{EXPECTED_REPOSITORY}/resolve/{EXPECTED_REVISION}/{item['path']}"
            try:
                request = urllib.request.Request(url, headers={"User-Agent": "Companera-Kokoro-verifier"})
                with urllib.request.urlopen(request, timeout=120) as source, temporary.open("wb") as target:
                    for block in iter(lambda: source.read(1024 * 1024), b""):
                        target.write(block)
                temporary.replace(path)
            except Exception as error:
                errors.append(f"{item['path']}: download failed: {error}")
                temporary.unlink(missing_ok=True)
                continue
        if not verified(path, item):
            errors.append(f"{item['path']}: size or SHA-256 mismatch")
    report = {"repository": EXPECTED_REPOSITORY, "revision": EXPECTED_REVISION,
              "file_count": len(files), "total_bytes": manifest["total_bytes"],
              "fully_verified": not errors, "errors": errors}
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if not errors else 1


if __name__ == "__main__":
    raise SystemExit(main())
