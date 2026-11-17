#!/usr/bin/env python3
"""Audit every text tensor in a pinned Qwen3.5 candidate against official weights.

Requires numpy and both checksum-verified safetensors files. Reads tensor data
through memory maps in small row batches; vision and MTP source tensors are
intentionally excluded from the text-only candidate.
"""
import argparse
import hashlib
import json
import struct
from pathlib import Path

import numpy as np

SOURCE_SHA256 = "aa33250c4fc64891ddfaba3a314fd9542ea371843c387178b425fbcc5ed680b1"
SOURCE_BYTES = 4_548_221_488
CANDIDATES = {
    "legacy4": (1_059_394_707, "9f79af2758dd875fb08d29dc61408033869ef4602d035870181d1b918fb7de7a", 4, "model."),
    "community8": (2_000_043_615, "83b2de89f09d18522cdf9f7da4a5f6167deb42965dee405f805852e2f18de79d", 8, "language_model.model."),
}


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def header(path):
    with path.open("rb") as stream:
        length = struct.unpack("<Q", stream.read(8))[0]
        if length > 100_000_000:
            raise ValueError(f"Unexpected safetensors header in {path}")
        contents = json.loads(stream.read(length))
    contents.pop("__metadata__", None)
    return 8 + length, contents


def tensor(path, start, info):
    dtype = {"BF16": "<u2", "F32": "<f4", "U32": "<u4"}[info["dtype"]]
    return np.memmap(path, dtype=dtype, mode="r", offset=start + info["data_offsets"][0],
                     shape=tuple(info["shape"]))


def float32(values, dtype):
    if dtype == "BF16":
        return (np.asarray(values, dtype=np.uint16).astype(np.uint32) << 16).view(np.float32)
    return np.asarray(values, dtype=np.float32)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("source", type=Path)
    parser.add_argument("--variant", choices=CANDIDATES, default="legacy4")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    candidate_bytes, candidate_sha, bits, prefix = CANDIDATES[args.variant]
    for path, size, digest in [(args.candidate, candidate_bytes, candidate_sha),
                               (args.source, SOURCE_BYTES, SOURCE_SHA256)]:
        if path.stat().st_size != size or sha256(path) != digest:
            raise SystemExit(f"Pinned size or SHA-256 mismatch: {path}")
    cs, candidate = header(args.candidate)
    ss, source = header(args.source)
    source_text = {key.removeprefix("model.language_model."): value
                   for key, value in source.items() if key.startswith("model.language_model.")}
    candidate_text = {key.removeprefix(prefix): value for key, value in candidate.items()}
    expected_names = set()
    results = []
    for name, original in sorted(source_text.items()):
        output = prefix + name
        source_array = tensor(args.source, ss, original)
        base = output.removesuffix(".weight")
        quantized = output.endswith(".weight") and base + ".scales" in candidate
        if quantized:
            expected_names.update((output, base + ".scales", base + ".biases"))
            packed_info = candidate[output]
            scale_info = candidate[base + ".scales"]
            bias_info = candidate[base + ".biases"]
            rows, columns = original["shape"]
            if (len(original["shape"]) != 2 or original["dtype"] != "BF16"
                    or columns % 64
                    or packed_info["dtype"] != "U32"
                    or packed_info["shape"] != [rows, columns // (32 // bits)]
                    or scale_info["dtype"] != "BF16" or bias_info["dtype"] != "BF16"
                    or scale_info["shape"] != [rows, columns // 64]
                    or bias_info["shape"] != [rows, columns // 64]):
                raise ValueError(f"Invalid 4-bit layout: {output}")
            packed = tensor(args.candidate, cs, packed_info)
            scales = tensor(args.candidate, cs, scale_info)
            biases = tensor(args.candidate, cs, bias_info)
            count = 0
            absolute_error = 0.0
            squared_error = 0.0
            source_energy = 0.0
            maximum_error = 0.0
            for first in range(0, rows, 64):
                last = min(rows, first + 64)
                words = np.asarray(packed[first:last], dtype=np.uint32)
                unpacked = ((words[..., None] >> (np.arange(32 // bits, dtype=np.uint32) * bits))
                            & ((1 << bits) - 1))
                values = unpacked.reshape(last - first, columns // 64, 64).astype(np.float32)
                scale = float32(scales[first:last], "BF16")
                bias = float32(biases[first:last], "BF16")
                decoded = (values * scale[..., None] + bias[..., None]).reshape(last - first, columns)
                reference = float32(source_array[first:last], "BF16")
                delta = reference - decoded
                count += delta.size
                absolute_error += np.abs(delta).sum(dtype=np.float64)
                squared_error += np.square(delta).sum(dtype=np.float64)
                source_energy += np.square(reference).sum(dtype=np.float64)
                maximum_error = max(maximum_error, float(np.abs(delta).max()))
            results.append({"tensor": output, "kind": "quantized", "weights": count,
                            "mean_absolute_error": float(absolute_error / count),
                            "relative_rmse": float((squared_error / source_energy) ** 0.5),
                            "max_absolute_error": maximum_error})
        else:
            expected_names.add(output)
            actual = candidate[output]
            expected_shape = original["shape"]
            if name.endswith("linear_attn.conv1d.weight"):
                expected_shape = [expected_shape[0], expected_shape[2], expected_shape[1]]
            if actual["shape"] != expected_shape or actual["dtype"] not in ("BF16", "F32"):
                raise ValueError(f"Unexpected unquantized layout: {output}")
            original_values = float32(source_array, original["dtype"])
            if name.endswith("linear_attn.conv1d.weight"):
                original_values = original_values.transpose(0, 2, 1)
            # Qwen3.5 text sanitizer folds the RMSNorm unit offset into
            # weights before MLX loads them; linear-attention norm is excluded.
            folded_norm = (name == "norm.weight" or name.endswith((
                ".input_layernorm.weight", ".post_attention_layernorm.weight",
                ".self_attn.q_norm.weight", ".self_attn.k_norm.weight")))
            if folded_norm:
                original_values = original_values + 1
            actual_values = float32(tensor(args.candidate, cs, actual), actual["dtype"])
            maximum_error = float(np.abs(original_values - actual_values).max())
            results.append({"tensor": output, "kind": "unquantized", "weights": original_values.size,
                            "folded_norm_offset": folded_norm,
                            "max_absolute_error": maximum_error})
    unexpected = sorted(set(candidate) - expected_names)
    missing = sorted(expected_names - set(candidate))
    quantized = [item for item in results if item["kind"] == "quantized"]
    plain = [item for item in results if item["kind"] == "unquantized"]
    report = {"source_sha256": SOURCE_SHA256, "candidate_sha256": candidate_sha,
              "variant": args.variant, "numpy_version": np.__version__,
              "quantization": {"bits": bits, "group_size": 64},
              "source_text_tensors": len(source_text), "candidate_text_tensors": len(candidate),
              "quantized_tensors": len(quantized), "unquantized_tensors": len(plain),
              "quantized_weights_compared": sum(item["weights"] for item in quantized),
              "unquantized_weights_compared": sum(item["weights"] for item in plain),
              "unexpected_candidate_tensors": unexpected, "missing_candidate_tensors": missing,
              "maximum_plain_error": max(item["max_absolute_error"] for item in plain),
              "maximum_quantized_relative_rmse": max(item["relative_rmse"] for item in quantized),
              "maximum_quantized_absolute_error": max(item["max_absolute_error"] for item in quantized),
              "tensors": results}
    report["passed"] = bool(not unexpected and not missing and report["maximum_plain_error"] <= 0.02
                            and report["maximum_quantized_relative_rmse"] <= 0.15)
    if args.report:
        args.report.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({key: value for key, value in report.items() if key != "tensors"}, indent=2))
    if not report["passed"]:
        raise SystemExit("Text tensor coverage or source-value comparison failed")


if __name__ == "__main__":
    main()
