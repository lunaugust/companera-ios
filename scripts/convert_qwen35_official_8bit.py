#!/usr/bin/env python3
"""Reproduce a text-only affine 8-bit Qwen3.5-2B MLX conversion locally.

The source directory must contain the pinned official model, config, tokenizer,
tokenizer config, and chat template. Requires mlx==0.32.3 and mlx-lm==0.32.2.
This does not upload or modify the community checkpoint.
"""
import argparse
import hashlib
import importlib.metadata
import json
import struct
from pathlib import Path

SOURCE_SHA256 = {
    "model.safetensors": "aa33250c4fc64891ddfaba3a314fd9542ea371843c387178b425fbcc5ed680b1",
    "config.json": "ed1c1723241f23f7f4e23430759cbd7dcfb4103cbdfe052bfe7626b57c2615b4",
    "tokenizer.json": "5f9e4d4901a92b997e463c1f46055088b6cca5ca61a6522d1b9f64c4bb81cb42",
    "tokenizer_config.json": "49e2b6e395f959f077f1e992b338919c0d4a9732fc6e613995e06557f843500c",
    "chat_template.jinja": "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80",
}


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path, help="new, nonexistent output directory")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    if args.output.exists():
        raise SystemExit("Output directory already exists; choose a new path")
    if importlib.metadata.version("mlx") != "0.32.3" or importlib.metadata.version("mlx-lm") != "0.32.2":
        raise SystemExit("Use mlx==0.32.3 and mlx-lm==0.32.2")
    for name, expected in SOURCE_SHA256.items():
        path = args.source / name
        if sha256(path) != expected:
            raise SystemExit(f"Pinned official source SHA-256 mismatch: {path}")

    from mlx_lm.convert import convert
    convert(hf_path=str(args.source), mlx_path=str(args.output), quantize=True,
            q_bits=8, q_group_size=64, q_mode="affine")
    files = {path.name: {"bytes": path.stat().st_size, "sha256": sha256(path)}
             for path in sorted(args.output.iterdir()) if path.is_file()}
    config = json.loads((args.output / "config.json").read_text())
    with (args.output / "model.safetensors").open("rb") as stream:
        header_size = struct.unpack("<Q", stream.read(8))[0]
        if header_size > 100_000_000:
            raise SystemExit("Output safetensors header is unexpectedly large")
        header = json.loads(stream.read(header_size))
    tensors = [key for key in header if key != "__metadata__"]
    vision = [key for key in tensors if any(part in key.lower() for part in ("vision", "visual", "image_tower"))]
    if config.get("model_type") != "qwen3_5" or vision:
        raise SystemExit("Output is not the expected text-only Qwen3.5 checkpoint")
    if config.get("quantization", {}).get("bits") != 8 or config.get("quantization", {}).get("group_size") != 64:
        raise SystemExit("Output quantization differs from 8-bit group 64")
    report = {"source_repository": "Qwen/Qwen3.5-2B",
              "source_revision": "15852e8c16360a2fea060d615a32b45270f8a8fc",
              "source_sha256": SOURCE_SHA256,
              "mlx_version": importlib.metadata.version("mlx"),
              "mlx_lm_version": importlib.metadata.version("mlx-lm"),
              "transformers_version": importlib.metadata.version("transformers"),
              "conversion": {"quantize": True, "bits": 8, "group_size": 64, "mode": "affine"},
              "tensor_entries": len(tensors), "vision_named_tensors": vision,
              "files": files}
    if args.report:
        args.report.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"tensor_entries": len(tensors), "files": files}, indent=2))


if __name__ == "__main__":
    main()
