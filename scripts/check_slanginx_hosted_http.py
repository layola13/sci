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

def run(project, binary, directory, clients=4, connections="keepalive"):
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
        def request(conn, method, path, tag, close=False):
            headers = {"User-Agent": tag}
            if close:
                headers["Connection"] = "close"
            conn.request(method, path, headers=headers)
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
            group = threading.Barrier(clients)
            def client(i):
                c = None
                tags, live_endpoints = [], []
                try:
                    if connections == "keepalive":
                        c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                        c.connect()
                        original = c.sock
                    group.wait(timeout=5)
                    for seq, (method, path) in enumerate((("GET", "/hello.txt"), ("HEAD", "/hello.txt"),
                                                         ("GET", "/missing-owned.txt"), ("GET", "/hello.txt"))):
                        if connections == "churn":
                            c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                            c.connect()
                            live_endpoints.append(c.sock.getsockname())
                        tag = f"owned-client-{i}-r{seq}"
                        request(c, method, path, tag, close=connections == "churn")
                        if connections == "keepalive":
                            assert c.sock is original, f"{tag} did not reuse the original TCP socket"
                        else:
                            c.close()
                            c = None
                        tags.append(tag)
                    if connections == "churn":
                        assert len(set(live_endpoints)) == len(tags), "expected separate fresh TCP endpoints"
                    return tags
                finally:
                    if c is not None:
                        c.close()
            with concurrent.futures.ThreadPoolExecutor(clients) as pool:
                tags = ["owned-ready"] + [tag for group_tags in pool.map(client, range(clients)) for tag in group_tags]
            for _ in range(100):
                rows = log.read_text().splitlines() if log.is_file() else []
                if len(rows) >= len(tags):
                    break
                time.sleep(.02)
            assert len(rows) == len(tags) and all(sum(tag in row for row in rows) == 1 for tag in tags)
            assert server.poll() is None and "serve model merged" in stdout.read_text()
            threads = next((x.split()[1] for x in Path(f"/proc/{server.pid}/status").read_text().splitlines()
                            if x.startswith("Threads:")), "unknown")
            print(f"PASS default merged workers; carriers_requested={os.environ.get('SA_TASK_CARRIERS', 'default')}, "
                  f"observed_process_threads={threads}, server_affinity={sorted(os.sched_getaffinity(server.pid))}; "
                  f"1 ready + {clients} client(s) x 4 {connections} replies, 32 B GET/HEAD/404; "
                  f"{len(rows)} exact access lines; server alive")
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
    p.add_argument("--clients", type=int, default=4, choices=range(1, 9))
    p.add_argument("--connections", choices=("keepalive", "churn"), default="keepalive")
    args = p.parse_args()
    run(args.project, args.binary, args.work_dir, args.clients, args.connections)
