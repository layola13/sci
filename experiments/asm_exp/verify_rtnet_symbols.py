#!/usr/bin/env python3
"""段 41f-rtnet 验收：HTTP/TLS/UDP/cookie 四族 sa_std 运行时符号。

只走 asm 路（emit_x86 -> as --64 -> ld -static -> run），不调用 LLVM。
UDP / cookie / TLS / HTTP-client / HTTP-server 五个端到端语料逐个串行，
HTTP 两侧只用本机回环，不依赖外网。期望 stdout 逐字节核对。

用法：
  ASM_EMIT_BIN=/tmp/asm_emit_rtnet python3 verify_rtnet_symbols.py --prep
  ASM_EMIT_BIN=/tmp/asm_emit_rtnet python3 verify_rtnet_symbols.py
"""
import argparse
import http.server
import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import link_model as lm

PROG = lm.EXP / "programs"
SIMPLE = [
    ("udp", "sy_rtnet_udp.sa", b"UDP_OK\n"),
    ("cookie", "sy_rtnet_cookie.sa", b"COOKIE_OK\n"),
    ("tls", "sy_rtnet_tls.sa", b"TLS_OK\n"),
]


def build(rel):
    """emit -> as -> ld；只编译不运行（server 用例需自行拉起并联调）。"""
    path = lm.ROOT / rel
    stem = str(rel).replace("/", "__")[:-3]
    s = lm.OUT / (stem + ".s")
    o = lm.OUT / (stem + ".o")
    e = lm.OUT / (stem + ".exe")
    t0 = time.perf_counter()
    r = lm.run([lm.EMIT_BIN, str(path), str(s)])
    if r.returncode != 0:
        return None, 0.0, "GAP_emit:" + (r.stderr or r.stdout).decode(errors="replace")[:160]
    r = lm.run(["as", "--64", "-o", str(o), str(s)])
    if r.returncode != 0:
        return None, 0.0, "GAP_as:" + r.stderr.decode(errors="replace")[:160]
    r = lm.do_link(e, [lm.OUT / "entry_stub.o", lm.OUT / "sa_std_runtime.o", o])
    ms = (time.perf_counter() - t0) * 1000
    if r.returncode != 0:
        err = (r.stderr or r.stdout).decode(errors="replace")
        undef = []
        for sym in lm.UNDEF_RE.findall(err):
            if sym not in undef:
                undef.append(sym)
        return None, ms, "HOST:" + ",".join(undef[:6]) if undef else "GAP_ld:" + err[:160]
    return e, ms, "PASS_LINK"


def run_exe(exe, timeout=10):
    try:
        a = subprocess.run([str(exe)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        return a.returncode, a.stdout, a.stderr
    except subprocess.TimeoutExpired as e:
        return "timeout", e.stdout or b"", e.stderr or b""


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def patched_source(src_name, old_port, new_port):
    text = (PROG / src_name).read_text(encoding="utf-8")
    assert old_port in text
    text = text.replace(old_port, str(new_port))
    stem = "rtnet_" + src_name[:-3] + "_" + str(new_port)
    rel = "experiments/asm_exp/out_t5_link/" + stem + ".sa"
    (lm.OUT / (stem + ".sa")).write_text(text, encoding="utf-8")
    return rel


def dechunk(raw):
    out = bytearray()
    i = 0
    while i < len(raw):
        j = raw.find(b"\r\n", i)
        if j < 0:
            break
        size_line = raw[i:j].split(b";", 1)[0]
        try:
            sz = int(size_line, 16)
        except ValueError:
            break
        if sz == 0:
            break
        i = j + 2
        out += raw[i:i + sz]
        i += sz
        if raw[i:i + 2] == b"\r\n":
            i += 2
    return bytes(out)


class Echo(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n)
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


def http_client_case():
    port = free_port()
    rel = patched_source("sy_rtnet_http_client.sa", "18090", port)
    exe, ms, verdict = build(rel)
    if exe is None:
        return dict(family="http-client", verdict=verdict, asm_ms=round(ms, 3), match=False)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", port), Echo)
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    try:
        rc, out, err = run_exe(exe)
    finally:
        srv.shutdown()
        srv.server_close()
        th.join(timeout=3)
    exp = b"CLIENT_OK\n"
    return dict(family="http-client", verdict=verdict, asm_ms=round(ms, 3), run_rc=rc,
                expected=repr(exp), actual=repr(out), stderr=repr(err[:200]),
                match=bool(verdict == "PASS_LINK" and rc == 0 and out == exp))


def http_server_case():
    port = free_port()
    rel = patched_source("sy_rtnet_http_server.sa", "18091", port)
    exe, ms, verdict = build(rel)
    if exe is None:
        return dict(family="http-server", verdict=verdict, asm_ms=round(ms, 3), match=False)
    proc = subprocess.Popen([str(exe)], stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    response = b""
    try:
        sk = None
        deadline = time.time() + 5
        while time.time() < deadline and sk is None:
            try:
                sk = socket.create_connection(("127.0.0.1", port), timeout=1)
            except OSError:
                if proc.poll() is not None:
                    break
                time.sleep(0.02)
        if sk is not None:
            req = (b"POST /stream HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                   b"content-type: text/plain\r\nContent-Length: 4\r\n"
                   b"Connection: close\r\n\r\nping")
            sk.sendall(req)
            while True:
                chunk = sk.recv(4096)
                if not chunk:
                    break
                response += chunk
            sk.close()
        out, err = proc.communicate(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
        out, err = proc.communicate()
    exp_body = b"data: first\n\ndata: second\n\n"
    body = dechunk(response.split(b"\r\n\r\n", 1)[1]) if b"\r\n\r\n" in response else b""
    exp_out = b"SRV_OK\n"
    ok = (proc.returncode == 0 and out == exp_out and body == exp_body and
          response.startswith(b"HTTP/1.1 200"))
    return dict(family="http-server", verdict=verdict, asm_ms=round(ms, 3), run_rc=proc.returncode,
                expected=repr(exp_out), actual=repr(out), body=repr(body),
                stderr=repr(err[:200]), match=bool(ok))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prep", action="store_true")
    args = ap.parse_args()
    if args.prep or not lm.ARCHIVE.exists():
        lm.prep()
    rows = []
    for family, src, exp in SIMPLE:
        rel = "experiments/asm_exp/programs/" + src
        ver = "HOST"
        r = lm.link_one(family, pathlib.PurePosixPath(rel))
        exe, ms, verdict = None, r["ms"], r["verdict"]
        if verdict == "PASS_LINK":
            exe = lm.OUT / (str(rel).replace("/", "__")[:-3] + ".exe")
        else:
            ms = r["ms"]
        if exe is not None:
            rc, out, err = run_exe(exe)
        else:
            rc, out, err = "?", b"", r.get("detail", "").encode()
        rows.append(dict(family=family, verdict=verdict, asm_ms=round(ms, 3), run_rc=rc,
                         expected=repr(exp), actual=repr(out), stderr=repr(err[:200]),
                         match=bool(verdict == "PASS_LINK" and rc == 0 and out == exp)))
    rows.append(http_client_case())
    rows.append(http_server_case())
    ok_all = True
    for row in rows:
        ok_all = ok_all and row["match"]
        print(json.dumps(row, ensure_ascii=False), flush=True)
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
