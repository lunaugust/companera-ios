"""Measure the exported Core AI resource folder for the T0 size gate."""

import json
import sys
from pathlib import Path


LIMIT_BYTES = 1024 * 1024 * 1024  # The plan's approximately 1 GB target, as 1 GiB.


def main() -> int:
    resource_dir = Path(sys.argv[1])
    report_path = Path(sys.argv[2])
    summary_path = Path(sys.argv[3])

    if not resource_dir.is_dir():
        raise SystemExit(f"Missing exported resource folder: {resource_dir}")

    files = sorted(path for path in resource_dir.rglob("*") if path.is_file())
    if not files or not any(path.suffix == ".aimodel" for path in resource_dir.iterdir()):
        raise SystemExit("Export has no top-level .aimodel resource")

    total_bytes = sum(path.stat().st_size for path in files)
    report = {
        "model": "Qwen/Qwen2.5-1.5B-Instruct",
        "platform": "iOS",
        "compression": "4bit_weight_palettized_group8",
        "coreai_models_commit": "0bfb548d15729b49c1e2c9049e46548626db98ae",
        "resource_bytes": total_bytes,
        "limit_bytes": LIMIT_BYTES,
        "within_limit": total_bytes <= LIMIT_BYTES,
        "files": [
            {"path": str(path.relative_to(resource_dir)), "bytes": path.stat().st_size}
            for path in files
        ],
    }
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    summary = (
        "## Qwen2.5 1.5B iOS export\n\n"
        f"Exported resources: **{total_bytes:,} bytes ({total_bytes / LIMIT_BYTES:.3f} GiB)**  \n"
        f"Size target: **{LIMIT_BYTES:,} bytes (1 GiB)**  \n"
        f"Result: **{'within target' if report['within_limit'] else 'over target'}**\n\n"
        "This measures exported resources only. Built app size and on-device performance "
        "still need separate validation.\n"
    )
    with summary_path.open("a", encoding="utf-8") as summary_file:
        summary_file.write(summary)
    print(summary)
    return 0 if report["within_limit"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
