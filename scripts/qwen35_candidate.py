#!/usr/bin/env python3
"""Inspect the pinned Qwen3.5 text-only candidate without changing the shipping model.

Use --download DIR to retrieve and verify the pinned snapshot, then repeat with
--local DIR for an offline check. A nonzero exit indicates missing or mismatched
files. Model size is reported without imposing a resource limit.
"""
import argparse
import hashlib
import json
import pathlib
import struct
import urllib.request

LEGACY_REPOSITORY = "augible/qwen3.5-2b-4bit-text-mlx"
LEGACY_REVISION = "32e916591456521be0b009c344dfc424e7d3f1e2"
LEGACY_FILES = {
    "model.safetensors": (1059394707, "9f79af2758dd875fb08d29dc61408033869ef4602d035870181d1b918fb7de7a"),
    "tokenizer.json": (19989325, "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"),
    "chat_template.jinja": (7706, "a27c0b3885192a9d1e10bfec0329136275e60e64b77d3bfb132924d317f971f6"),
    "config.json": (3787, "d803d030f9b3e7a44c3ddf385b73c16b4ddf85e492b4480e4450de3761a7f3a2"),
    "tokenizer_config.json": (1161, "95c557768e6b88a7128befc7bfd3c7de50e5d51af9b8b33a9f4dee0e04f99679"),
}
COMMUNITY8_REPOSITORY = "DreamFoundries/Qwen3.5-2B-8bit"
COMMUNITY8_REVISION = "3212227ea0c612279c75597e2045c29a34910218"
COMMUNITY8_FILES = {
    "model.safetensors": (2000043615, "83b2de89f09d18522cdf9f7da4a5f6167deb42965dee405f805852e2f18de79d"),
    "tokenizer.json": (19989325, "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"),
    "config.json": (2625, "562a3d5264ec78616357528b4f8095de0d398ce0d25d462df978627c9de75bb0"),
    "tokenizer_config.json": (1161, "95c557768e6b88a7128befc7bfd3c7de50e5d51af9b8b33a9f4dee0e04f99679"),
    "chat_template.jinja": (7755, "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"),
    "model.safetensors.index.json": (60786, "d233c6e841b70f564703ddeb69fd6cd7bad07bc8f9974a8a47b9cf5b1edaa313"),
}


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--variant", choices=("legacy4", "community8"), default="community8")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--download", type=pathlib.Path, help="download the pinned files into this directory")
    group.add_argument("--local", type=pathlib.Path, help="verify files already downloaded")
    args = parser.parse_args()
    repository, revision, files, model_type = (
        (LEGACY_REPOSITORY, LEGACY_REVISION, LEGACY_FILES, "qwen3_5_text")
        if args.variant == "legacy4" else
        (COMMUNITY8_REPOSITORY, COMMUNITY8_REVISION, COMMUNITY8_FILES, "qwen3_5")
    )
    directory = args.download or args.local
    report = {"repository": repository, "revision": revision, "files": {}, "errors": []}
    if args.download:
        directory.mkdir(parents=True, exist_ok=True)
        for name in files:
            url = f"https://huggingface.co/{repository}/resolve/{revision}/{name}"
            target = directory / name
            try:
                request = urllib.request.Request(url, headers={"User-Agent": "Companera-Qwen35-probe"})
                temporary = target.with_suffix(target.suffix + ".partial")
                with urllib.request.urlopen(request, timeout=120) as source, temporary.open("wb") as dest:
                    while block := source.read(1024 * 1024):
                        dest.write(block)
                temporary.replace(target)
            except Exception as error:
                report["errors"].append(f"{name}: download failed: {error}")
    for name, (expected_size, expected_hash) in files.items():
        info = {"expected_bytes": expected_size, "expected_sha256": expected_hash}
        if directory:
            path = directory / name
            if not path.is_file():
                report["errors"].append(f"{name}: missing")
            else:
                info["actual_bytes"] = path.stat().st_size
                info["actual_sha256"] = digest(path)
                if info["actual_bytes"] != expected_size:
                    report["errors"].append(f"{name}: size mismatch")
                if expected_hash and info["actual_sha256"] != expected_hash:
                    report["errors"].append(f"{name}: checksum mismatch")
                if name == "chat_template.jinja":
                    info["supports_enable_thinking"] = "enable_thinking" in path.read_text()
        report["files"][name] = info
    if directory and (directory / "config.json").is_file() and (directory / "model.safetensors").is_file():
        try:
            config = json.loads((directory / "config.json").read_text())
            with (directory / "model.safetensors").open("rb") as source:
                header_size = struct.unpack("<Q", source.read(8))[0]
                if header_size > 100_000_000:
                    raise ValueError("safetensors header is unexpectedly large")
                header = json.loads(source.read(header_size))
            tensor_names = [name for name in header if name != "__metadata__"]
            vision_names = [name for name in tensor_names if any(part in name.lower() for part in ("vision", "visual", "image_tower"))]
            report["architecture"] = {"model_type": config.get("model_type"), "tensor_count": len(tensor_names),
                                      "vision_named_tensors": vision_names}
            if config.get("model_type") != model_type or vision_names:
                report["errors"].append("unexpected model type or vision-named tensors")
        except Exception as error:
            report["errors"].append(f"architecture inspection failed: {error}")
    total = sum(size for size, _ in files.values())
    report["expected_resource_bytes"] = total
    report["fully_verified"] = bool(directory) and not report["errors"] and all(h for _, h in files.values())
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if report["fully_verified"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
