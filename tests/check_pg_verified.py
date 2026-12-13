"""One owned loopback endpoint, throwaway CA, and a single synthetic order."""
import argparse
import base64
import hashlib
import hmac
import json
import select
import socket
import ssl
import struct
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def certificates(work):
    def generate(*args):
        subprocess.run(["openssl", *args], cwd=work, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    for root in ("db-test", "other-test"):
        generate("req", "-newkey", "rsa:2048", "-nodes", "-x509", "-days", "1",
                 "-sha256", "-subj", f"/CN={root}", "-keyout", f"{root}.key",
                 "-out", f"{root}.pem", "-addext", "basicConstraints=critical,CA:true")
        generate("x509", "-in", f"{root}.pem", "-outform", "DER", "-out", f"{root}.der")
    for name in ("localhost", "orders.test"):
        generate("req", "-newkey", "rsa:2048", "-nodes", "-subj", f"/CN={name}",
                 "-keyout", f"{name}.key", "-out", "leaf.csr")
        (work / "leaf.ext").write_text(
            f"basicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:{name}\n")
        generate("x509", "-req", "-in", "leaf.csr", "-CA", "db-test.pem",
                 "-CAkey", "db-test.key", "-CAcreateserial", "-sha256", "-days", "1",
                 "-extfile", "leaf.ext", "-out", f"{name}.pem")


def u32(n):
    return struct.pack("!I", n)


def exact(stream, n):
    assert 0 <= n <= 4096
    data = bytearray()
    while len(data) < n:
        part = stream.recv(n - len(data))
        if not part:
            raise EOFError("incomplete test frame")
        data.extend(part)
    return bytes(data)


def read(stream, kind=b""):
    assert exact(stream, len(kind)) == kind
    return exact(stream, int.from_bytes(exact(stream, 4), "big") - 4)


def frame(kind, body):
    return kind + u32(len(body) + 4) + body


def orders(stream):
    # This single fixed fixture uses the same public vector as sa_pg_test.zig.
    startup = read(stream)
    assert startup.startswith(u32(196608) + b"user\0alice\0database\0orders\0")
    stream.sendall(frame(b"R", u32(10) + b"SCRAM-SHA-256\0\0"))
    initial = read(stream, b"p")
    assert initial.startswith(b"SCRAM-SHA-256\0")
    bare = initial.split(b"\0", 1)[1][4:].removeprefix(b"n,,")
    assert bare.startswith(b"n=alice,r=")
    nonce = bare.split(b",r=")[1] + b"ServerNonce"
    first = b"r=" + nonce + b",s=AAECAwQFBgcICQoLDA0ODw==,i=4096"
    stream.sendall(frame(b"R", u32(11) + first))
    final = b"c=biws,r=" + nonce
    message = b",".join([bare, first, final])
    salted = hashlib.pbkdf2_hmac("sha256", b"wonderland", bytes(range(16)), 4096)

    def mac(key, data):
        return hmac.digest(key, data, "sha256")

    key = mac(salted, b"Client Key")
    sig = mac(hashlib.sha256(key).digest(), message)
    proof = bytes(a ^ b for a, b in zip(key, sig))
    assert hmac.compare_digest(read(stream, b"p"), final + b",p=" + base64.b64encode(proof))
    verifier = base64.b64encode(mac(mac(salted, b"Server Key"), message))
    ready = frame(b"Z", b"I")
    stream.sendall(frame(b"R", u32(12) + b"v=" + verifier) + frame(b"R", u32(0)) + ready)
    assert read(stream, b"Q") == b"SELECT 420\0"
    field = b"\0\1amount\0" + struct.pack("!IhIhih", 0, 0, 23, 4, -1, 0)
    stream.sendall(frame(b"T", field) + frame(b"D", b"\0\1" + u32(3) + b"420")
                   + frame(b"C", b"SELECT 1\0") + ready)
    assert read(stream, b"X") == b""


def serve(listener, case, work):
    raw, _ = listener.accept()
    with raw:
        raw.settimeout(5)
        assert exact(raw, 8) == u32(8) + u32(80877103)
        if case == "no-tls":
            raw.sendall(b"N")
            assert raw.recv(1) == b""
            return "unsupported"
        name = "orders.test" if case == "name" else "localhost"
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(work / f"{name}.pem", work / f"{name}.key")
        names = []
        context.set_servername_callback(lambda _ss, host, _ctx: names.append(host))
        raw.sendall(b"S")
        try:
            secured = context.wrap_socket(raw, server_side=True)
        except (ssl.SSLError, ConnectionResetError):
            assert case in ("name", "trust") and names == ["localhost"]
            return "unverified"
        with secured:
            assert case == "verified" and names == ["localhost"]
            orders(secured)
            return secured.version()


def run(executable, work, case):
    anchor = "other-test.der" if case == "trust" else "db-test.der"
    with socket.socket() as listener, ThreadPoolExecutor(1) as worker:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        listener.settimeout(6)
        service = None if case == "deny" else worker.submit(serve, listener, case, work)
        subprocess.run([executable, str(listener.getsockname()[1]), work / anchor, case], check=True)
        result = service.result() if service else "not dialed"
        assert not select.select([listener], [], [], 0)[0]
        return result


def main():
    if not __debug__:
        raise SystemExit("assertions must be enabled")
    p = argparse.ArgumentParser()
    p.add_argument("client", type=Path)
    p.add_argument("--scratch", required=True, type=Path)
    args = p.parse_args()
    with tempfile.TemporaryDirectory(dir=args.scratch.resolve()) as tmp:
        work = Path(tmp)
        certificates(work)
        print(json.dumps({case: run(args.client.resolve(strict=True), work, case)
                          for case in ["deny", "no-tls", "name", "trust", "verified"]}))


if __name__ == "__main__":
    main()
