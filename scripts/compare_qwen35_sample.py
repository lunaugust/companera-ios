#!/usr/bin/env python3
"""Compare a few quantized embedding groups to the pinned official checkpoint.

This is a provenance spot check, not proof of conversion correctness. It reads
only safetensors headers and a few HTTP byte ranges; it does not download the
full models or alter their files.
"""
import json
import struct
import urllib.request

CANDIDATE = "https://huggingface.co/augible/qwen3.5-2b-4bit-text-mlx/resolve/32e916591456521be0b009c344dfc424e7d3f1e2/model.safetensors"
OFFICIAL = "https://huggingface.co/Qwen/Qwen3.5-2B/resolve/15852e8c16360a2fea060d615a32b45270f8a8fc/model.safetensors-00001-of-00001.safetensors"


def read_range(url, offset, size):
    request = urllib.request.Request(url, headers={"Range": f"bytes={offset}-{offset + size - 1}", "User-Agent": "Companera-Qwen35-provenance"})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = response.read(size + 1)
        if response.status != 206 or len(data) != size:
            raise ValueError(f"server did not honor byte range at {offset}")
        return data


def header(url):
    size = struct.unpack("<Q", read_range(url, 0, 8))[0]
    if size > 100_000_000:
        raise ValueError("unexpected safetensors header size")
    return 8 + size, json.loads(read_range(url, 8, size))


def bf16(value):
    return struct.unpack("<f", struct.pack("<I", value << 16))[0]


def main():
    candidate_start, candidate = header(CANDIDATE)
    source_start, source = header(OFFICIAL)
    weight = candidate["model.embed_tokens.weight"]
    scale = candidate["model.embed_tokens.scales"]
    bias = candidate["model.embed_tokens.biases"]
    original = source["model.language_model.embed_tokens.weight"]
    if (weight["dtype"], weight["shape"], scale["dtype"], bias["dtype"], original["dtype"], original["shape"]) != (
        "U32", [248320, 256], "BF16", "BF16", "BF16", [248320, 2048]
    ):
        raise ValueError("unexpected embedding layout")
    samples = []
    for row, group in [(0, 0), (123, 5), (10000, 17)]:
        packed = struct.unpack("<8I", read_range(CANDIDATE, candidate_start + weight["data_offsets"][0] + (row * 256 + group * 8) * 4, 32))
        index = (row * 32 + group) * 2
        s = bf16(struct.unpack("<H", read_range(CANDIDATE, candidate_start + scale["data_offsets"][0] + index, 2))[0])
        b = bf16(struct.unpack("<H", read_range(CANDIDATE, candidate_start + bias["data_offsets"][0] + index, 2))[0])
        unquantized = [bf16(x) for x in struct.unpack("<64H", read_range(OFFICIAL, source_start + original["data_offsets"][0] + (row * 2048 + group * 64) * 2, 128))]
        decoded = [((word >> (4 * i)) & 15) * s + b for word in packed for i in range(8)]
        errors = [abs(a - z) for a, z in zip(unquantized, decoded)]
        samples.append({"row": row, "group": group, "weights": len(errors), "mean_absolute_error": sum(errors) / len(errors),
                        "max_absolute_error": max(errors), "scale_magnitude": abs(s), "source_maximum_magnitude": max(map(abs, unquantized))})
    print(json.dumps({"candidate_revision": "32e916591456521be0b009c344dfc424e7d3f1e2", "official_revision": "15852e8c16360a2fea060d615a32b45270f8a8fc", "samples": samples,
                      "interpretation": "Spot check only; does not prove source revision or conversion correctness."}, indent=2))


if __name__ == "__main__":
    main()
