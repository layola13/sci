# Fake MySQL server (mysql_native_password): handshake, read response, OK.
import socket, struct, subprocess, sys, threading

def packet(payload, seq):
    return struct.pack('<I', len(payload))[:3] + bytes([seq]) + payload

def read_packet(c):
    hdr = b''
    while len(hdr) < 4:
        chunk = c.recv(4 - len(hdr))
        if not chunk: return None
        hdr += chunk
    ln = hdr[0] | hdr[1] << 8 | hdr[2] << 16
    data = b''
    while len(data) < ln:
        chunk = c.recv(ln - len(data))
        if not chunk: return None
        data += chunk
    return data

CAPS = 0x00000200 | 0x00008000 | 0x00080000 | 0x00000001 | 0x00000008 | 0x00000200
# CLIENT_PROTOCOL_41 | CLIENT_SECURE_CONNECTION | CLIENT_PLUGIN_AUTH | LONG_PASSWORD | CONNECT_WITH_DB
CAPS = 0x200 | 0x8000 | 0x80000 | 0x1 | 0x8

def handshake():
    salt1 = b'12345678'
    salt2 = b'abcdefghijkl'
    p = bytes([10]) + b'8.0.0-fake\x00' + struct.pack('<I', 42) + salt1 + b'\x00'
    p += struct.pack('<H', CAPS & 0xFFFF) + bytes([45]) + struct.pack('<H', 2)
    p += struct.pack('<H', (CAPS >> 16) & 0xFFFF) + bytes([21]) + b'\x00' * 10
    p += salt2 + b'\x00' + b'mysql_native_password\x00'
    return p

def serve(listener, results, key):
    listener.settimeout(10)
    try:
        c, _ = listener.accept()
    except socket.timeout:
        results[key] = 'no-conn'
        return
    c.sendall(packet(handshake(), 0))
    resp = read_packet(c)
    results[key] = resp
    if key == 'switch-loop':
        # Ping-pong AuthSwitchRequest; count token replies until the
        # client hangs up. A bounded client replies at most once.
        replies = 0
        c.settimeout(5)
        try:
            for seq in range(2, 12):
                c.sendall(packet(b'\xfe' + b'mysql_native_password\x00' + b'12345678abcdefghijkl\x00', seq))
                r = read_packet(c)
                if r is None:
                    break
                replies += 1
        except (ConnectionError, socket.timeout, BrokenPipeError):
            pass
        results[key] = replies
        c.close()
        return
    c.sendall(packet(b'\x00\x00\x00\x02\x00\x00\x00', 2))  # OK
    c.close()

def run_case(probe, mode):
    listener = socket.socket()
    listener.bind(('127.0.0.1', 0))
    listener.listen(1)
    port = listener.getsockname()[1]
    results = {}
    t = threading.Thread(target=serve, args=(listener, results, mode), daemon=True)
    t.start()
    out = subprocess.run([probe, str(port), mode], capture_output=True, text=True,
                         env={'SA_POLICY_ALLOW_ALL': '1', 'PATH': '/usr/bin:/bin'}, timeout=20)
    t.join(timeout=11)
    listener.close()
    return out.stdout.strip(), results.get(mode)

def main():
    probe = sys.argv[1]
    ok = True
    out, resp = run_case(probe, 'good')
    good = out.startswith('rc=0') and resp not in (None, 'no-conn') and b'alice\x00' in resp and b'app\x00' in resp
    print('good    ', out, 'PASS' if good else 'FAIL')
    ok &= good
    out, replies = run_case(probe, 'switch-loop')
    good = out.startswith('rc=-102') and isinstance(replies, int) and replies <= 1
    print('switch-loop', out, 'replies:', replies, 'PASS' if good else 'FAIL')
    ok &= good
    for mode in ('nul-user', 'nul-db'):
        out, resp = run_case(probe, mode)
        good = out.startswith('rc=-22') and resp == 'no-conn'
        print(mode, out, 'server:', resp, 'PASS' if good else 'FAIL')
        ok &= good
    sys.exit(0 if ok else 1)

if __name__ == '__main__':
    main()
