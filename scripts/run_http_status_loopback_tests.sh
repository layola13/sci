#!/bin/sh
# Run the loopback HTTP status behavior test.
#
# tests/http_status_behavior.sla needs a stub on 127.0.0.1:18741 that
# answers 200 for /ok and 404 for anything else. Loopback must also be
# kept out of any configured http_proxy, otherwise the client sends the
# request to the proxy and fails with step code 2504 after a ~31s
# backoff. This runner starts such a stub, forces loopback to bypass
# the proxy, runs the test, and always stops the stub on the way out.
#
# Usage (from anywhere): scripts/run_http_status_loopback_tests.sh
# Override the compiler with SA_BIN if needed.
set -eu

SCI_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SCI_ROOT"

SA_BIN="${SA_BIN:-$SCI_ROOT/zig-out/bin/sa}"

# `sa test` links with `zig cc`; make sure a zig is reachable even from
# a clean shell that does not have the toolchain on PATH.
if ! command -v zig >/dev/null 2>&1; then
  for z in /tmp/opencode/zig /tmp/opencode/toolchain/node_modules/@zigc/linux-x64/bin /opt/zig /tools/zig; do
    if [ -x "$z/zig" ]; then
      PATH="$z:$PATH"
      export PATH
      break
    fi
  done
fi

# 127.0.0.1 is never a proxy target. Set both casings because HTTP
# clients in the toolchain consult either one.
export no_proxy=127.0.0.1
export NO_PROXY=127.0.0.1
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1
export SA_STD_DIR="$SCI_ROOT/sa_std"

WORK="$(mktemp -d /tmp/sa_http_status_stub.XXXXXX)"
cat >"$WORK/stub.py" <<'PY'
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/ok":
            body, code = b"ok", 200
        else:
            body, code = b"", 404
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", 18741), Handler).serve_forever()
PY

python3 "$WORK/stub.py" >"$WORK/stub.log" 2>&1 </dev/null &
STUB_PID=$!
cleanup() {
  kill "$STUB_PID" 2>/dev/null || true
  wait "$STUB_PID" 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# Wait until the stub accepts connections before starting the test.
python3 - <<'PY'
import socket
import sys
import time

deadline = time.time() + 10
while True:
    try:
        s = socket.create_connection(("127.0.0.1", 18741), timeout=0.5)
        s.close()
        break
    except OSError:
        if time.time() > deadline:
            print("stub did not start on 127.0.0.1:18741", file=sys.stderr)
            sys.exit(1)
        time.sleep(0.1)
PY

if ! timeout 120 "$SA_BIN" test tests/http_status_behavior.sla; then
  echo "stub log:" >&2
  cat "$WORK/stub.log" >&2 || true
  exit 1
fi
echo "http status behavior loopback tests: PASS"
