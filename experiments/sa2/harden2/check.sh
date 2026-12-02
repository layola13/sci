#!/usr/bin/env bash
# SA2 hardening batch 2 verification: only this batch, no full suite.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python3 "$HERE/check.py" | tee "$HERE/final-check.txt"
