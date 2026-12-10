#!/usr/bin/env python3
"""Bounded default-configuration HTTP readiness for a separately built slanginx binary.

The immutable 32-byte file and sample configuration are supplied by --project.
Only the loopback port and owned access log are replaced. This checks semantics,
not speed. A client that silently reconnects is not counted as a keepalive pass.
"""
import argparse
import concurrent.futures
import http.client
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import threading
import time

def run(project, binary, directory):
    project, binary = project.resolve(strict=True), binary.resolve(strict=True)
    sample = (project / "slanginx.toml").read_text()
    body = (project / "www/hello.txt").read_bytes()
    assert len(body) == 32 and re.search(r'^host = "127\.0\.0\.1"$', sample, re.M)
    assert not re.search(r"^(workers|serve_model)\s*=", sample, re.M), "not the default config"
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory, prefix="hosted-http-") as temporary:
        stage = Path(temporary).resolve()
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        log, conf, stdout = stage / "access.log", stage / "server.toml", stage / "server.log"
        for pattern, value in ((r"^port = .+$", f"port = {port}"),
                               (r"^access_log = .+$", f'access_log = "{log}"')):
            sample, n = re.subn(pattern, value, sample, flags=re.M)
            assert n == 1
        conf.write_text(sample)
        with stdout.open("wb") as stream:
            server = subprocess.Popen([binary], cwd=project, stdout=stream, stderr=stream,
                                      env=dict(os.environ, SLANGINX_CONFIG=str(conf), SA_POLICY_ALLOW_ALL="1"))
        def request(conn, method, path, tag):
            conn.request(method, path, headers={"User-Agent": tag})
            r = conn.getresponse()
            data = r.read()
            expected = (404, b"not found\n") if path != "/hello.txt" else (200, body)
            assert (r.status, int(r.getheader("Content-Length"))) == (expected[0], len(expected[1])), tag
            assert data == (b"" if method == "HEAD" else expected[1]), tag
        try:
            for _ in range(100):
                if server.poll() is not None:
                    raise RuntimeError(f"server stopped ({server.returncode}): {stdout.read_text()}")
                c = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                try:
                    request(c, "GET", "/hello.txt", "owned-ready")
                    break
                except ConnectionRefusedError:
                    time.sleep(.03)
                finally:
                    c.close()
            else:
                raise RuntimeError("server did not become ready")
            group = threading.Barrier(4)
            def client(i):
                c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                try:
                    c.connect()
                    original = c.sock
                    group.wait(timeout=5)
                    tags = []
                    for seq, (method, path) in enumerate((("GET", "/hello.txt"), ("HEAD", "/hello.txt"),
                                                         ("GET", "/missing-owned.txt"), ("GET", "/hello.txt"))):
                        tag = f"owned-client-{i}-r{seq}"
                        request(c, method, path, tag)
                        assert c.sock is original, f"{tag} was not served on the original socket"
                        tags.append(tag)
                    return tags
                finally:
                    c.close()
            with concurrent.futures.ThreadPoolExecutor(4) as pool:
                tags = ["owned-ready"] + [tag for group_tags in pool.map(client, range(4)) for tag in group_tags]
            for _ in range(100):
                rows = log.read_text().splitlines() if log.is_file() else []
                if len(rows) >= len(tags):
                    break
                time.sleep(.02)
            assert len(rows) == len(tags) and all(sum(tag in row for row in rows) == 1 for tag in tags)
            assert server.poll() is None and "serve model merged" in stdout.read_text()
            print(f"PASS default merged; 1 ready + 4 concurrent clients x 4 replies on same sockets; "
                  f"32 B GET, HEAD, 404; {len(rows)} exact access lines; server alive")
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("--project", "--binary", "--work-dir"):
        p.add_argument(arg, type=Path, required=True)
    args = p.parse_args()
    run(args.project, args.binary, args.work_dir)
