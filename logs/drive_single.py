#!/usr/bin/env python3
"""Drive the sa-std-unit test binary (zig 0.17.1 test runner, --listen=- server
protocol) one test at a time, each in a FRESH process, so a test's result is
not polluted by another test clearing the process-global policy context.

Wire format (std.zig.Server / std.zig.Client):
  header: tag u32 LE, bytes_len u32 LE, then body.
  client->server: exit=0, query_test_metadata=4, run_test=5 (body: u32 index)
  server->client: zig_version=0, test_metadata=3, test_results=4, test_started=5
  test_metadata body: string_bytes_len u32, tests_len u32,
      names[tests_len] u32, panic_msgs[tests_len] u32, string_bytes
  test_results body: index u32, flags u64 (status = flags & 0b11: 0 pass 1 fail 2 skip)
"""
import json
import os
import struct
import subprocess
import sys

BIN = "/media/vdb/ruili/sa-std-unit-work/.zig-cache/o/b505d9bced28b9e5794e3153fa9445d8/test"
CWD = "/media/vdb/ruili/sa-std-unit-work"


def read_msg(f):
    hdr = f.read(8)
    if len(hdr) < 8:
        return None, None
    tag, n = struct.unpack("<II", hdr)
    body = f.read(n) if n else b""
    return tag, body


def send_msg(p, tag, body=b""):
    p.stdin.write(struct.pack("<II", tag, len(body)) + body)
    p.stdin.flush()


def base_env(mode):
    env = dict(os.environ)
    for k in list(env):
        if k.startswith("SA_POLICY") or k.startswith("SA_AUDIT"):
            del env[k]
    if mode == "allow-all":
        env["SA_POLICY_ALLOW_ALL"] = "1"
    return env


def get_metadata(mode):
    env = base_env(mode)
    p = subprocess.Popen(
        [BIN, "--cache-dir=./.zig-cache", "--seed=0", "--listen=-"],
        cwd=CWD, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )
    send_msg(p, 4)  # query_test_metadata
    names = []
    while True:
        tag, body = read_msg(p.stdout)
        if tag is None:
            break
        if tag == 3:  # test_metadata
            sbl, n = struct.unpack("<II", body[:8])
            offs = struct.unpack("<%dI" % n, body[8:8 + 4 * n])
            sbytes = body[8 + 8 * n:8 + 8 * n + sbl]
            for o in offs:
                end = sbytes.index(b"\x00", o)
                names.append(sbytes[o:end].decode())
            break
    send_msg(p, 0)  # exit
    p.wait(timeout=30)
    return names


def run_one(mode, index, timeout=120):
    env = base_env(mode)
    err_path = "/media/vdb/ruili/sa-std-unit-work/logs/single_%s_%d.stderr" % (mode, index)
    with open(err_path, "wb") as ef:
        p = subprocess.Popen(
            [BIN, "--cache-dir=./.zig-cache", "--seed=0", "--listen=-"],
            cwd=CWD, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=ef,
        )
        send_msg(p, 5, struct.pack("<I", index))  # run_test
        status = None
        try:
            while True:
                tag, body = read_msg(p.stdout)
                if tag is None:
                    break
                if tag == 4:  # test_results
                    idx, flags = struct.unpack("<IQ", body[:12])
                    status = flags & 0b11
                    break
        finally:
            try:
                send_msg(p, 0)
            except BrokenPipeError:
                pass
            try:
                p.wait(timeout=15)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
    return status


STATUS = {0: "PASS", 1: "FAIL", 2: "SKIP", None: "NO-RESULT"}


def main():
    targets = json.load(open(sys.argv[1]))  # list of test-name substrings
    names = get_metadata("allow-all")
    print("total tests: %d" % len(names))
    out = []
    for sub in targets:
        hits = [i for i, n in enumerate(names) if sub in n]
        if not hits:
            print("NOT-FOUND: %s" % sub)
            out.append({"target": sub, "found": False})
            continue
        if len(hits) > 1:
            print("AMBIGUOUS %s -> %s" % (sub, [names[i] for i in hits]))
        i = hits[0]
        res = {}
        for mode in ("allow-all", "no-env"):
            st = run_one(mode, i)
            res[mode] = STATUS[st]
        print("[%d] %s | allow-all=%s no-env=%s" % (i, names[i], res["allow-all"], res["no-env"]))
        out.append({"target": sub, "name": names[i], "index": i, **res})
    json.dump(out, open("/media/vdb/ruili/sa-std-unit-work/logs/single_results.json", "w"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
