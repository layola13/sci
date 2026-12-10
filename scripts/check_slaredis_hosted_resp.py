#!/usr/bin/env python3
"""Ordinary loopback semantics with independent clients and an explicit Redis serving model.
The default model deliberately leaves SLAREDIS_LOOP_MODEL unset. Carrier count is
set by the caller; it does not assert that a poll loop became parallel.
"""
import argparse
import concurrent.futures
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

def reply(f, *, max_bulk=128):
    line = f.readline(256)
    if not line.endswith(b"\r\n"):
        raise RuntimeError("valid request did not receive a complete response")
    kind, data = line[:1], line[1:-2]
    if kind == b"+":
        return data
    if kind == b":":
        return int(data)
    if kind == b"$":
        n = int(data)
        assert 0 <= n <= max_bulk
        body = f.read(n+2)
        assert len(body) == n+2 and body[-2:] == b"\r\n"
        return body[:-2]
    if kind == b"*":
        n = int(data)
        assert 0 <= n <= 8
        return [reply(f, max_bulk=max_bulk) for _ in range(n)]
    raise RuntimeError(f"unexpected reply family {kind!r}")

def exchange(s, f, words, *, max_bulk=128):
    args = [word if isinstance(word, bytes) else word.encode() for word in words]
    s.sendall(b"*%d\r\n" % len(args) + b"".join(b"$%d\r\n"%len(a)+a+b"\r\n" for a in args))
    return reply(f, max_bulk=max_bulk)

def command(s, f, words, expected):
    actual = exchange(s, f, words)
    if actual != expected:
        raise AssertionError(f"{words[0]}: expected {expected!r}, got {actual!r}")

def run(binary, directory, clients, model):
    binary = binary.resolve(strict=True)
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory, prefix="hosted-redis-") as folder:
        stage = Path(folder)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        env = dict(os.environ, SLAREDIS_HOST="127.0.0.1", SLAREDIS_PORT=str(port), SA_POLICY_ALLOW_ALL="1")
        for key in ("SLAREDIS_PASSWORD", "SLAREDIS_AOF_PATH", "SLAREDIS_LOOP_MODEL"):
            env.pop(key, None)
        if model == "poll":
            env["SLAREDIS_LOOP_MODEL"] = "poll"
        with (stage/"server.log").open("wb") as log:
            server = subprocess.Popen([binary], cwd=stage, env=env, stdout=log, stderr=log)
        try:
            for _ in range(120):
                if server.poll() is not None:
                    raise RuntimeError(f"{model} stopped before accepting connections (exit {server.returncode})")
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=.25) as conn:
                        conn.settimeout(4)
                        with conn.makefile("rb") as f:
                            command(conn, f, ["PING"], b"PONG")
                    break
                except ConnectionRefusedError:
                    time.sleep(.025)
            else:
                raise RuntimeError(f"{model} did not become ready")
            together = threading.Barrier(clients)
            def one(i):
                key, seq = f"owned-{i}-count", f"owned-{i}-list"
                with socket.create_connection(("127.0.0.1", port), timeout=4) as conn, conn.makefile("rb") as f:
                    together.wait(timeout=5)
                    for words, value in ((["PING"], b"PONG"), (["SET",key,"40"],b"OK"), (["GET",key],b"40"),
                                         (["INCR",key],41), (["INCR",key],42), (["RPUSH",seq,"a","b"],2),
                                         (["LRANGE",seq,"0","-1"],[b"a",b"b"])):
                        command(conn, f, words, value)
            with concurrent.futures.ThreadPoolExecutor(clients) as pool:
                list(pool.map(one, range(clients)))
            assert server.poll() is None
            threads = next((x.split()[1] for x in Path(f"/proc/{server.pid}/status").read_text().splitlines()
                            if x.startswith("Threads:")), "unknown")
            print(f"PASS model={model}, carriers_requested={env.get('SA_TASK_CARRIERS','default')}, "
                  f"observed_process_threads={threads}, server_affinity={sorted(os.sched_getaffinity(server.pid))}; "
                  f"1 ready PING + {clients} client(s) x 7 valid commands; exact responses, server alive")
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
    p.add_argument("--binary", type=Path, required=True)
    p.add_argument("--work-dir", type=Path, required=True)
    p.add_argument("--clients", choices=range(1,9), type=int, default=1)
    p.add_argument("--model", choices=("default", "poll"), default="default")
    a = p.parse_args()
    run(a.binary, a.work_dir, a.clients, a.model)
