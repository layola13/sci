#!/bin/bash
# Run the psa GAP-net N-3 loopback header-enumeration tests:
# start the fixed-response stub on 127.0.0.1:18742, run the
# SLA tests against THIS tree's sa_std, stop the stub.
#
# Usage (from anywhere):  tests/run_psa_gapnet_http_tests.sh
# Expects to run from the sa_plugin_sla repo root environment:
# SA_PLUGIN_DEV=1 is set here; SA_STD_DIR is pointed at this
# sci tree. The `sa` binary is taken from $SA_BIN if set, else
# from this tree's zig-out.
set -u
SCI_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SA_BIN="${SA_BIN:-$SCI_ROOT/zig-out/bin/sa}"
# SLA tests run from the sa_plugin_sla repo root (the plugin's
# test harness resolves from there); override with
# SA_PLUGIN_ROOT if the plugin tree lives elsewhere.
PLUGIN_ROOT="${SA_PLUGIN_ROOT:-/content/sa_all/sa_plugin_sla}"
if [ -d "$PLUGIN_ROOT" ]; then cd "$PLUGIN_ROOT"; fi
export PATH="/tools/zig:$PATH"

python3 "$SCI_ROOT/tests/psa_gapnet_http_stub.py" &
STUB_PID=$!
trap 'kill $STUB_PID 2>/dev/null' EXIT
sleep 1

SA_PLUGIN_DEV=1 SLA_NO_FRESHNESS_CACHE=1 SA_STD_DIR="$SCI_ROOT/sa_std" \
    "$SA_BIN" test "$SCI_ROOT/tests/psa_gapnet_http_headers.sla"
