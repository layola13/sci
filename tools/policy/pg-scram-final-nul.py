#!/usr/bin/env python3
"""Fake SCRAM-SHA-256 PostgreSQL server for pg-scram-final-nul probe.

Usage: pg-scram-final-nul.py CASE PORT
Cases: good (valid server-final), bad (wrong signature),
skip (AuthenticationOk without SASLFinal), trailing (valid
signature plus a trailing attribute), downgrade (valid SASLFinal
then cleartext request: client must not send the password),
double-cleartext (cleartext asked twice). Prints SAW=1 on accept.
"""
import base64
import hashlib
import hmac
import socket
import struct
import sys

case, port = sys.argv[1], int(sys.argv[2])
PASSWORD = b"secret"
SALT = b"0123456789abcdef"
ITERATIONS = 4096


def recv_exact(conn, n):
    data = b""
    while len(data) < n:
        chunk = conn.recv(n - len(data))
        if not chunk:
            raise ConnectionError("eof")
        data += chunk
    return data


def msg(kind, body):
    return kind + struct.pack(">I", len(body) + 4) + body


srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", port))
srv.listen(1)
srv.settimeout(10)
try:
    conn, _ = srv.accept()
except socket.timeout:
    print("SAW=0")
    sys.exit(0)
print("SAW=1", flush=True)
conn.settimeout(10)

# Startup message (untyped): length + protocol + params.
length = struct.unpack(">I", recv_exact(conn, 4))[0]
recv_exact(conn, length - 4)
if case == "double-cleartext":
    conn.sendall(msg(b"R", struct.pack(">I", 3)))
    hdr = recv_exact(conn, 5)
    plen = struct.unpack(">I", hdr[1:])[0]
    recv_exact(conn, plen - 4)  # first password
    conn.sendall(msg(b"R", struct.pack(">I", 3)))  # ask again: must refuse
    conn.settimeout(3)
    try:
        data = conn.recv(4096)
        print("SECOND_PW=%d" % (1 if data else 0), flush=True)
    except (ConnectionError, socket.timeout):
        print("SECOND_PW=0", flush=True)
    sys.exit(0)

# AuthenticationSASL offering SCRAM-SHA-256.
conn.sendall(msg(b"R", struct.pack(">I", 10) + b"SCRAM-SHA-256\0\0"))
# SASLInitialResponse: 'p' + mechanism cstr + int32 len + client-first.
hdr = recv_exact(conn, 5)
plen = struct.unpack(">I", hdr[1:])[0]
body = recv_exact(conn, plen - 4)
mech_end = body.index(b"\0")
first_len = struct.unpack(">I", body[mech_end + 1:mech_end + 5])[0]
client_first = body[mech_end + 5:mech_end + 5 + first_len].decode()
assert client_first.startswith("n,,n=")
client_first_bare = client_first[3:]
client_nonce = client_first_bare.split(",r=")[1]
server_nonce = client_nonce + "ServerNoncePart123"
server_first = "r=%s,s=%s,i=%d" % (
    server_nonce, base64.b64encode(SALT).decode(), ITERATIONS)
conn.sendall(msg(b"R", struct.pack(">I", 11) + server_first.encode()))
# SASLResponse: client-final.
hdr = recv_exact(conn, 5)
plen = struct.unpack(">I", hdr[1:])[0]
client_final = recv_exact(conn, plen - 4).decode()
without_proof = client_final.rsplit(",p=", 1)[0]
auth_message = "%s,%s,%s" % (client_first_bare, server_first, without_proof)
salted = hashlib.pbkdf2_hmac("sha256", PASSWORD, SALT, ITERATIONS)
server_key = hmac.new(salted, b"Server Key", hashlib.sha256).digest()
server_sig = hmac.new(server_key, auth_message.encode(), hashlib.sha256).digest()

if case in ("good", "sql-nul"):
    final = "v=" + base64.b64encode(server_sig).decode()
    conn.sendall(msg(b"R", struct.pack(">I", 12) + final.encode()))
elif case == "bad":
    final = "v=" + base64.b64encode(b"\0" * 32).decode()
    conn.sendall(msg(b"R", struct.pack(">I", 12) + final.encode()))
elif case == "trailing":
    final = "v=" + base64.b64encode(server_sig).decode() + ",e=other-error"
    conn.sendall(msg(b"R", struct.pack(">I", 12) + final.encode()))
elif case == "skip":
    pass  # no SASLFinal at all
elif case == "downgrade":
    final = "v=" + base64.b64encode(server_sig).decode()
    conn.sendall(msg(b"R", struct.pack(">I", 12) + final.encode()))
    conn.sendall(msg(b"R", struct.pack(">I", 3)))  # cleartext after SASL
    conn.settimeout(3)
    try:
        data = conn.recv(4096)
        print("CLEARTEXT_PW=%d" % (1 if b"secret" in data else 0), flush=True)
    except (ConnectionError, socket.timeout):
        print("CLEARTEXT_PW=0", flush=True)
    sys.exit(0)
else:
    raise SystemExit("unknown case " + case)

conn.sendall(msg(b"R", struct.pack(">I", 0)))
conn.sendall(msg(b"S", b"server_version\0" + b"16.0\0"))
conn.sendall(msg(b"K", struct.pack(">II", 4242, 777)))
conn.sendall(msg(b"Z", b"I"))
try:
    while conn.recv(4096):
        pass
except (ConnectionError, socket.timeout):
    pass
