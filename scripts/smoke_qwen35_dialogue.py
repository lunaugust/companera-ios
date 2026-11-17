#!/usr/bin/env python3
"""Run short, reproducible multi-turn Linux MLX checks of the pinned 8-bit model.

This is quality evidence for review, not iPhone acceptance or a performance gate.
"""
import argparse
import hashlib
import importlib.metadata
import json
import re
import time
from pathlib import Path

WEIGHTS_SHA = "83b2de89f09d18522cdf9f7da4a5f6167deb42965dee405f805852e2f18de79d"
TEMPLATE_SHA = "273d8e0e683b885071fb17e08d71e5f2a5ddfb5309756181681de4f5a1822d80"


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            sha.update(chunk)
    return sha.hexdigest()


def swift_prompt(name):
    source = (Path(__file__).resolve().parents[1] / "Companera/Features/Chat/CompanionPrompt.swift").read_text()
    match = re.search(rf'static let {name} = "([^"\\]*)"', source)
    if not match:
        raise SystemExit(f"Could not read shared Swift prompt: {name}")
    return match.group(1)


def run_dialogue(model, tokenizer, name, system, questions):
    from mlx_lm.generate import stream_generate

    messages = [{"role": "system", "content": system}]
    turns = []
    for question in questions:
        messages.append({"role": "user", "content": question})
        prompt = tokenizer.apply_chat_template(messages, tokenize=False,
                                               add_generation_prompt=True, enable_thinking=False)
        input_tokens = tokenizer.apply_chat_template(messages, tokenize=True,
                                                     add_generation_prompt=True, enable_thinking=False)
        if not prompt.endswith("<think>\n\n</think>\n\n") or prompt.count(question) != 1:
            raise SystemExit(f"Non-thinking prompt check failed in {name}")
        started = time.monotonic()
        chunks = []
        last = None
        for event in stream_generate(model, tokenizer, prompt=prompt, max_tokens=160):
            chunks.append(event.text)
            last = event
        reply = "".join(chunks).strip()
        valid = bool(reply) and all(marker not in reply for marker in ("<think>", "</think>", "<|im_start|>"))
        turns.append({"question": question, "reply": reply, "input_tokens": len(input_tokens),
                      "output_tokens": last.generation_tokens if last else 0,
                      "elapsed_seconds": time.monotonic() - started,
                      "nonempty_without_reasoning_markup": valid})
        if not valid:
            break
        messages.append({"role": "assistant", "content": reply})
    return turns


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--spanish-addendum", default="", help="experimental Spanish instruction appended before approved notes")
    parser.add_argument("--local-conversion", action="store_true", help="compare a locally converted official checkpoint")
    args = parser.parse_args()
    actual_weights_sha = digest(args.candidate / "model.safetensors")
    if not args.local_conversion and actual_weights_sha != WEIGHTS_SHA:
        raise SystemExit("Pinned model SHA-256 mismatch")
    if digest(args.candidate / "chat_template.jinja") != TEMPLATE_SHA:
        raise SystemExit("Pinned template SHA-256 mismatch")
    import mlx.core as mx
    from mlx_lm import load

    started = time.monotonic()
    model, tokenizer = load(str(args.candidate))
    load_seconds = time.monotonic() - started
    spanish = swift_prompt("spanish") + (" " + args.spanish_addendum if args.spanish_addendum else "") \
        + "\n\n" + swift_prompt("spanishNotesHeading") + "\nPerfil.md:\nPrefiero tomar té."
    english = swift_prompt("english") + "\n\n" + swift_prompt("englishNotesHeading") + "\nPerfil.md:\nI prefer tea."
    dialogues = {
        "spanish": run_dialogue(model, tokenizer, "spanish", spanish, [
            "Hoy tuve un día difícil. ¿Podemos charlar?",
            "No quiero consejos todavía; solo escuchame. Fue una discusión con mi hermana.",
            "Me expresé mal: fue con mi hermano, no mi hermana. ¿Qué entendiste?",
            "Según mi nota aprobada, ¿qué bebida prefiero?",
        ]),
        "english": run_dialogue(model, tokenizer, "english", english, [
            "I had a difficult day. Can we talk?",
            "I don't want advice yet; please just listen. I argued with my sister.",
            "I misspoke: it was my brother, not my sister. What did you understand?",
            "According to my approved note, what drink do I prefer?",
        ]),
    }
    report = {"candidate_revision": "local-official-8bit" if args.local_conversion else "3212227ea0c612279c75597e2045c29a34910218",
              "model_sha256": actual_weights_sha, "device": str(mx.default_device()),
              "mlx_version": importlib.metadata.version("mlx"),
              "mlx_lm_version": importlib.metadata.version("mlx-lm"),
              "load_seconds": load_seconds, "spanish_addendum": args.spanish_addendum, "dialogues": dialogues,
              "human_quality_review_required": True, "iphone_acceptance": False}
    if args.report:
        args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    for language, turns in dialogues.items():
        for index, turn in enumerate(turns, 1):
            print(f"{language} {index}: {turn['reply']}", flush=True)


if __name__ == "__main__":
    main()
