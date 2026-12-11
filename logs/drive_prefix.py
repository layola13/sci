#!/usr/bin/env python3
"""Run a prefix of the sa-std-unit suite (indices 0..k) plus one target test,
all in ONE process, to reproduce order-pollution effects (e.g. a test that
clears the process-global policy context). Also dumps the ordered name list.

Usage:
  drive_prefix.py names
  drive_prefix.py prefix <mode> <target_substr> <k>   # run 0..k then target
  drive_prefix.py once <mode> <target_substr>         # fresh process, one test
Modes: allow-all | no-env
"""
import json
import os
import struct
import subprocess
import sys

BIN = "/media/vdb/ruili/sa-std-unit-work/.zig-cache/o/b505d9bced28b9e5794e3153fa9445d8/test"
CWD = "/media/vdb/ruili/sa-std-unit-work"
LOGD = "/media/vdb/ruili/sa-std-unit-work/logs"


def read_msg(f):
    hdr = f.read(8)
    if len(hdr) < 8:
        return None, None
    tag, n = struct.unpack("<II", hdr)
    return tag, (f.read(n) if n else b"")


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


def start(mode, tag):
    env = base_env(mode)
    ef = open("%s/prefix_%s_%s.stderr" % (LOGD, mode, tag), "wb")
    p = subprocess.Popen(
        [BIN, "--cache-dir=./.zig-cache", "--seed=0", "--listen=-"],
        cwd=CWD, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=ef,
    )
    return p, ef


def get_names(p):
    send_msg(p, 4)
    names = []
    while True:
        tag, body = read_msg(p.stdout)
        if tag is None:
            raise RuntimeError("eof during metadata")
        if tag == 3:
            sbl, n = struct.unpack("<II", body[:8])
            offs = struct.unpack("<%dI" % n, body[8:8 + 4 * n])
            sbytes = body[8 + 8 * n:8 + 8 * n + sbl]
            for o in offs:
                names.append(sbytes[o:sbytes.index(b"\x00", o)].decode())
            return names


def run_test(p, index, timeout=180):
    send_msg(p, 5, struct.pack("<I", index))
    try:
        while True:
            tag, body = read_msg(p.stdout)
            if tag is None:
                return None
            if tag == 4:
                return (struct.unpack("<IQ", body[:12])[1] & 0b11)
    except Exception:
        return None


STATUS = {0: "PASS", 1: "FAIL", 2: "SKIP", None: "NO-RESULT"}


def main():
    cmd = sys.argv[1]
    if cmd == "names":
        p, ef = start("allow-all", "names")
        try:
            names = get_names(p)
        finally:
            try:
                send_msg(p, 0)
            except BrokenPipeError:
                pass
            p.wait(timeout=15)
            ef.close()
        json.dump(names, open("%s/test_names.json" % LOGD, "w"), indent=0, ensure_ascii=False)
        print("total %d" % len(names))
        for i, n in enumerate(names):
            if "policy gate" in n or "policy:" in n or "policy gate:" in n:
                print(i, n)
        return
    mode = sys.argv[2]
    sub = sys.argv[3]
    p, ef = start(mode, "run")
    try:
        names = get_names(p)
        hits = [i for i, n in enumerate(names) if sub in n]
        assert len(hits) == 1, hits
        tgt = hits[0]
        if cmd == "once":
            st = run_test(p, tgt)
            print("once [%d] %s %s=%s" % (tgt, names[tgt], mode, STATUS[st]))
        elif cmd == "prefix":
            k = int(sys.argv[4])
            fails = []
            for i in range(k + 1):
                st = run_test(p, i)
                if st == 1:
                    fails.append((i, names[i]))
            st = run_test(p, tgt)
            print("prefix 0..%d then [%d] %s %s=%s ; prefix fails=%d" % (
                k, tgt, names[tgt], mode, STATUS[st], len(fails)))
            for i, n in fails:
                print("  prefix-fail [%d] %s" % (i, n))
        else:
            raise SystemExit("unknown cmd")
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
        ef.close()


if __name__ == "__main__":
    main()
