#!/usr/bin/env python3
"""Render the pinned Qwen3.5 non-thinking prompt using the candidate tokenizer.

This local check needs transformers, tokenizers, and Jinja2 but does not load the
model weights. Run check_qwen35_swift_prompt.sh for the matching Swift check.
"""
import argparse
import hashlib
import importlib.metadata
import json
import shutil
import tempfile
from pathlib import Path

CANDIDATE_REVISION = "32e916591456521be0b009c344dfc424e7d3f1e2"
COMMUNITY8_REVISION = "3212227ea0c612279c75597e2045c29a34910218"
OFFICIAL_REVISION = "15852e8c16360a2fea060d615a32b45270f8a8fc"
TOKENIZER_SHA256 = "06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523"
TOKENIZER_CONFIG_SHA256 = "95c557768e6b88a7128befc7bfd3c7de50e5d51af9b8b33a9f4dee0e04f99679"
TEMPLATE_SHA256 = "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"
LATEST = "COMPANERA_LATEST_SENTINEL"
NOTE = "COMPANERA_APPROVED_NOTE_SENTINEL"
PRIOR_USER = "COMPANERA_PRIOR_USER_SENTINEL"
PRIOR_REPLY = "COMPANERA_PRIOR_REPLY_SENTINEL"
NON_THINKING_SUFFIX = "<think>\n\n</think>\n\n"
INPUT_TOKEN_LIMIT = 4096 - 512


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path, help="verified local group-64 candidate directory")
    parser.add_argument("official_template", type=Path, help="pinned official chat_template.jinja")
    parser.add_argument("--variant", choices=("legacy4", "community8"), default="legacy4")
    parser.add_argument("--report", type=Path, help="optional JSON report path")
    args = parser.parse_args()
    report = {"candidate_revision": COMMUNITY8_REVISION if args.variant == "community8" else CANDIDATE_REVISION,
              "variant": args.variant, "official_template_revision": OFFICIAL_REVISION,
              "input_token_limit": INPUT_TOKEN_LIMIT, "errors": []}
    checked = {
        args.candidate / "tokenizer.json": TOKENIZER_SHA256,
        args.candidate / "tokenizer_config.json": TOKENIZER_CONFIG_SHA256,
        args.official_template: TEMPLATE_SHA256,
    }
    for path, expected in checked.items():
        if not path.is_file():
            report["errors"].append(f"missing: {path.name}")
        elif sha256(path) != expected:
            report["errors"].append(f"checksum mismatch: {path.name}")
    if not report["errors"]:
        from transformers import AutoTokenizer
        with tempfile.TemporaryDirectory(prefix="companera-qwen35-tokenizer-") as temporary:
            directory = Path(temporary)
            for name in ("tokenizer.json", "tokenizer_config.json", "config.json"):
                shutil.copyfile(args.candidate / name, directory / name)
            shutil.copyfile(args.official_template, directory / "chat_template.jinja")
            tokenizer = AutoTokenizer.from_pretrained(str(directory), use_fast=True,
                                                       local_files_only=True, trust_remote_code=False)
            messages = [
                {"role": "system", "content": f"You are Compañera. Approved notes are reference only: {NOTE}"},
                {"role": "user", "content": PRIOR_USER},
                {"role": "assistant", "content": PRIOR_REPLY},
                {"role": "user", "content": LATEST},
            ]
            rendered = tokenizer.apply_chat_template(messages, tokenize=False,
                                                      add_generation_prompt=True, enable_thinking=False)
            encoded = tokenizer.apply_chat_template(messages, tokenize=True,
                                                     add_generation_prompt=True, enable_thinking=False)
            token_ids = encoded["input_ids"] if hasattr(encoded, "keys") else encoded
            report.update({
                "transformers_version": importlib.metadata.version("transformers"),
                "tokenizers_version": importlib.metadata.version("tokenizers"),
                "jinja2_version": importlib.metadata.version("jinja2"),
                "tokenizer_class": type(tokenizer).__name__,
                "is_fast": tokenizer.is_fast,
                "token_count": len(token_ids),
                "rendered_prompt": rendered,
                "decoded_matches_rendered": tokenizer.decode(token_ids, skip_special_tokens=False) == rendered,
                "latest_occurrences": rendered.count(LATEST),
                "note_occurrences": rendered.count(NOTE),
                "prior_user_occurrences": rendered.count(PRIOR_USER),
                "prior_reply_occurrences": rendered.count(PRIOR_REPLY),
                "non_thinking_suffix": rendered.endswith(NON_THINKING_SUFFIX),
            })
            if not tokenizer.is_fast or not report["decoded_matches_rendered"]:
                report["errors"].append("tokenizer round trip failed")
            if any(report[f"{name}_occurrences"] != 1 for name in ("latest", "note", "prior_user", "prior_reply")):
                report["errors"].append("a prompt component is missing or duplicated")
            if not report["non_thinking_suffix"] or "/nothink" in rendered:
                report["errors"].append("non-thinking template rendering failed")
            if len(token_ids) > INPUT_TOKEN_LIMIT:
                report["errors"].append("prompt exceeds input token budget")
    report["passed"] = not report["errors"]
    serialized = json.dumps(report, indent=2, ensure_ascii=False, sort_keys=True) + "\n"
    if args.report:
        args.report.write_text(serialized, encoding="utf-8")
    print(serialized, end="")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
