#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
export COMPANERA_FINAL_BUILD=1
exec "$repo/scripts/xtool-qwen35-integrated.sh" "$@"
