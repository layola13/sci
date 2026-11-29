#!/usr/bin/env python3
"""Fixed-response loopback stub for tests/psa_gapnet_http_headers.sla.

Answers every GET on 127.0.0.1:18742 with 200 and a fixed
header set that includes a duplicated X-Multi header — the
case the by-name lookup (sa_http_client_resp_get_header)
cannot express and psa GAP-net N-3 enumeration exists for:

    Content-Type: text/plain
    X-Multi: one
    X-Multi: two
    Content-Length: 2
    (plus BaseHTTPRequestHandler's own Server / Date)

Body is "ok". Run via tests/run_psa_gapnet_http_tests.sh.
"""
from http.server import BaseHTTPRequestHandler, HTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"ok"
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("X-Multi", "one")
        self.send_header("X-Multi", "two")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 18742), Handler).serve_forever()
