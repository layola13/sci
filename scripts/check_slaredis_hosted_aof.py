#!/usr/bin/env python3
"""Check normal AOF durability, including an absolute TTL, on an owned journal."""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time
from check_slaredis_hosted_resp import exchange


@contextmanager
def server(binary, stage, env, port):
    with (stage / "server.log").open("ab") as log:
        process = subprocess.Popen([binary], cwd=stage, env=env, stdout=log, stderr=log)
    try:
        for _ in range(120):
            if process.poll() is not None:
                raise RuntimeError(f"server stopped during startup: {process.returncode}")
            try:
                connection = socket.create_connection(("127.0.0.1", port), timeout=0.25)
            except OSError:
                time.sleep(0.025)
                continue
            break
        else:
            raise RuntimeError("owned server did not accept a connection")
        with connection, connection.makefile("rb") as stream:
            connection.settimeout(4)
            def ask(*words):
                return exchange(connection, stream, words, max_bulk=8192)
            assert ask("PING") == b"PONG"
            yield ask
            assert process.poll() is None
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=4)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def deadline(ask):
    before = time.monotonic_ns() // 1_000_000
    ttl = ask("PTTL", "deadline")
    after = time.monotonic_ns() // 1_000_000
    assert isinstance(ttl, int) and 0 < ttl <= 300000, ttl
    return before + ttl, after + ttl


def run(binary, directory, model):
    binary = binary.resolve(strict=True)
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory, prefix="hosted-aof-") as folder:
        stage = Path(folder).resolve()
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        journal = stage / "journal.aof"
        env = dict(os.environ, SLAREDIS_HOST="127.0.0.1", SLAREDIS_PORT=str(port),
                   SLAREDIS_AOF_PATH=str(journal), SLAREDIS_AOF_FSYNC="always", SA_POLICY_ALLOW_ALL="1")
        env.pop("SLAREDIS_PASSWORD", None)
        env.pop("SLAREDIS_LOOP_MODEL", None)
        if model == "poll":
            env["SLAREDIS_LOOP_MODEL"] = "poll"
        payload = b"normal-value-" * 400
        with server(binary, stage, env, port) as ask:
            assert ask("SET","deadline","owned","EX","300") == b"OK"
            original = deadline(ask)
            assert ask("RPUSH","list","a","b","c") == 3
            assert ask("LPUSH","list","z","y") == 5
            assert ask("ZADD","scores","2.5","high","0.125","low") == 2
            assert ask("SET","value",payload) == b"OK"
            assert ask("INCR","counter") == 1 and ask("INCR","counter") == 2
        nbytes = journal.stat().st_size
        assert nbytes > 4096, nbytes
        # Make reapplying a fresh relative TTL measurably different. The windows
        # account for query transit time; allow 100 ms of timer granularity.
        time.sleep(.5)
        with server(binary, stage, env, port) as ask:
            assert ask("GET","deadline") == b"owned"
            replayed = deadline(ask)
            assert original[0] - 100 <= replayed[1] and replayed[0] - 100 <= original[1], (original, replayed)
            assert ask("LRANGE","list","0","-1") == [b"y", b"z", b"a", b"b", b"c"]
            assert ask("ZSCORE","scores","high") == b"2.5" and ask("ZSCORE","scores","low") == b"0.125"
            assert ask("ZRANGE","scores","0","-1") == [b"low",b"high"]
            assert ask("GET","value") == payload and ask("GET","counter") == b"2"
        print(f"PASS {model}: {nbytes}-byte AOF, stable expiration, ordered list, two exact decimal scores, "
              f"{len(payload)}-byte value, counter=2 after a fresh process")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--model", choices=("default","poll"), required=True)
    args = parser.parse_args()
    run(args.binary, args.work_dir, args.model)
