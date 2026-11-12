#!/usr/bin/env python3
"""Convert pinned official Qwen3.5-2B to an experimental text-only MLX checkpoint.

Run on Apple silicon with the exact packages listed in the group-128 workflow.
The upstream Qwen3.5 model sanitizer selects text weights; this script checks
its output instead of deleting checkpoint tensors itself. A successful export
is not approval to ship or evidence of iPhone performance.
"""
import argparse
import hashlib
import importlib.metadata
import json
import platform
import shutil
import struct
import time
from pathlib import Path

SOURCE = "Qwen/Qwen3.5-2B"
REVISION = "15852e8c16360a2fea060d615a32b45270f8a8fc"
SOURCE_WEIGHTS = "model.safetensors-00001-of-00001.safetensors"
SOURCE_SHA256 = "aa33250c4fc64891ddfaba3a314fd9542ea371843c387178b425fbcc5ed680b1"
LIMIT = 1024 ** 3


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="nonexistent output directory")
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    from huggingface_hub import snapshot_download
    from mlx_lm import generate, load
    from mlx_lm.convert import convert

    if args.output.exists():
        raise SystemExit("Output directory must not already exist")
    source = Path(snapshot_download(repo_id=SOURCE, revision=REVISION,
        allow_patterns=["*.json", "*.safetensors", "*.jinja", "*.model", "*.txt", "LICENSE"]))
    source_weight = source / SOURCE_WEIGHTS
    source_hash = sha256(source_weight)
    if source_hash != SOURCE_SHA256:
        raise SystemExit("Official source weight checksum mismatch")

    started = time.monotonic()
    convert(hf_path=str(source), mlx_path=str(args.output), quantize=True,
            q_group_size=128, q_bits=4, q_mode="affine", trust_remote_code=False)
    conversion_seconds = time.monotonic() - started
    config = json.loads((args.output / "config.json").read_text())
    quantization = config.get("quantization", {})
    tensors = []
    for path in sorted(args.output.glob("*.safetensors")):
        with path.open("rb") as stream:
            length = struct.unpack("<Q", stream.read(8))[0]
            if length > 100_000_000:
                raise ValueError("Unexpected safetensors header size")
            header = json.loads(stream.read(length))
            tensors.extend(key for key in header if key != "__metadata__")
    vision = [key for key in tensors if any(part in key.lower() for part in ("vision", "visual", "image_tower"))]
    if not tensors or vision or quantization.get("bits") != 4 or quantization.get("group_size") != 128:
        raise SystemExit("Converted model failed its architecture or quantization check")

    shutil.copyfile(source / "LICENSE", args.output / "Qwen-LICENSE.txt")
    model, tokenizer = load(str(args.output))
    sentinel = "COMPANERA_CONVERSION_SENTINEL"
    rendered = tokenizer.apply_chat_template([{"role": "system", "content": "Respond briefly."},
                                               {"role": "user", "content": sentinel}],
                                              tokenize=False, add_generation_prompt=True, enable_thinking=False)
    if rendered.count(sentinel) != 1 or "<think>\n\n</think>" not in rendered:
        raise SystemExit("Non-thinking prompt check failed")
    response = generate(model, tokenizer, prompt=rendered, max_tokens=32, verbose=False)
    if not response.strip() or "<think>" in response or "</think>" in response:
        raise SystemExit("Conversion smoke test returned an empty response or reasoning markup")

    files = sorted(p for p in args.output.rglob("*") if p.is_file())
    total = sum(p.stat().st_size for p in files)
    report = {"source": SOURCE, "source_revision": REVISION, "source_weights_sha256": source_hash,
              "source_metadata": [{"path": p.name, "sha256": sha256(p)} for p in sorted(source.glob("*.json"))],
              "conversion": {"bits": 4, "group_size": 128, "mode": "affine", "seconds": conversion_seconds,
                             "mlx_lm": importlib.metadata.version("mlx-lm"), "mlx": importlib.metadata.version("mlx"),
                             "transformers": importlib.metadata.version("transformers"), "platform": platform.platform()},
              "model_type": config.get("model_type"), "tensor_count": len(tensors), "vision_named_tensors": vision,
              "resource_bytes": total, "limit_bytes": LIMIT, "within_resource_limit": total <= LIMIT,
              "python_prompt_check_passed": True, "python_smoke_response": response,
              "iphone_runtime_verified": False,
              "files": [{"path": str(p.relative_to(args.output)), "bytes": p.stat().st_size, "sha256": sha256(p)} for p in files]}
    args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
