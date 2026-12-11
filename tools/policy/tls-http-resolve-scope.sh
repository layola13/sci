#!/bin/sh
# Acceptance probe: the TLS/http/resolve host-authority gates must honour
# the existing central policy gate. Ordinary acceptance only; every file
# is created fresh in a private directory owned by this run. No operator
# files, no credentials, no vulnerability reproductions, no pressure tests.
#
# Usage: tls-http-resolve-scope.sh ABS_LIBSA_STD_A ABS_ICU_LIBDIR ABS_WORKDIR
# Modes (one process each, fresh fixtures): missing, denied, connect-only,
# listen-only, fs-read-approved, resolve-asym, managed-all, trusted.
# The C probe prints one PASS line per check and exits nonzero on any failure.
# A local HTTP server (python3) and a local TLS server (openssl s_server)
# serve loopback only; the probe never touches the network beyond 127.0.0.1.
set -eu
umask 077
archive=$1; libdir=$2; work=$3
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$work"
fixture=$(mktemp -d "$work/tls-http-resolve-scope.XXXXXXXX")
trap 'kill $http_pid $tls_pid 2>/dev/null || true; rm -rf -- "$fixture"' EXIT
cd "$fixture"

# Four free loopback ports: HTTP server, TLS server, http_server_start, start_v2.
ports=$(python3 -c "import socket
ps=[]
for _ in range(4):
    s=socket.socket(); s.bind(('127.0.0.1',0)); ps.append(s.getsockname()[1]); s.close()
print(' '.join(map(str,ps)))")
set -- $ports
http_port=$1; tls_port=$2; srv_port1=$3; srv_port2=$4

# Fixture CA + server cert (SAN localhost + 127.0.0.1), and cert/key pairs.
openssl req -x509 -newkey rsa:2048 -keyout ca.key -out ca.crt -days 2 -nodes \
    -subj "/CN=tls-gate-test-ca" \
    -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
openssl req -newkey rsa:2048 -keyout server.key -out server.csr -nodes \
    -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" 2>/dev/null
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out server.crt -days 2 -copy_extensions copy 2>/dev/null
mkdir -p approved other
cp server.crt approved/cert.pem; cp server.key approved/key.pem
cp server.crt other/cert.pem; cp server.key other/key.pem
printf 'hello-tls-gate\n' > index.html

# Loopback servers (started once, shared by all modes; the probe's gate
# decisions are the only thing that varies between modes).
python3 -m http.server "$http_port" --bind 127.0.0.1 --directory "$fixture" >/dev/null 2>&1 &
http_pid=$!
openssl s_server -accept "127.0.0.1:$tls_port" -cert server.crt -key server.key \
    -quiet -naccept 100 >/dev/null 2>&1 &
tls_pid=$!
# Wait until both servers answer (bounded; a missing server fails loudly).
for _ in 1 2 3 4 5 6 7 8 9 10; do
    python3 -c "import socket;socket.create_connection(('127.0.0.1',$http_port),timeout=1).close()" 2>/dev/null && break || sleep 1
done
python3 -c "import socket,ssl;socket.create_connection(('127.0.0.1',$tls_port),timeout=2).close()" 2>/dev/null || true

# Link with zig cc: the archive pulls Zig compiler-rt builtins (__cmptf2
# via std.json float parsing) that the system libgcc does not provide.
ZIG=${ZIG:-/tools/zig/zig}
"$ZIG" cc -Wall -Wextra -Werror -I"$repo/src/runtime" "$repo/tools/policy/tls-http-resolve-scope.c" "$archive" \
    -no-pie -Wl,--gc-sections -L"$libdir" -licuuc -licudata -lm -lgcc -lpthread -ldl -lz -o check

for mode in missing denied connect-only listen-only fs-read-approved resolve-asym managed-all trusted; do
    mkdir "$mode"
    cp -r approved other ca.crt "$mode/"
    cp index.html "$mode/" 2>/dev/null || true
    (
        cd "$mode"
        unset SA_POLICY_REQUIRED SA_POLICY_ALLOW_ALL SA_POLICY_JSON SA_POLICY_FILE SA_POLICY_TOKENS_JSON SA_AUDIT_FILE
        case "$mode" in
            denied) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"deny"},"fs":{"mode":"deny"}}}' ;;
            connect-only) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow-list","allow":["connect:127.0.0.1:*"]}}}' ;;
            listen-only) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow-list","allow":["listen:127.0.0.1:*"]}}}' ;;
            fs-read-approved) export SA_POLICY_JSON='{"permissions":{"fs":{"mode":"allow-list","read":["approved"]}}}' ;;
            resolve-asym) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow-list","allow":["connect:localhost:*"]}}}' ;;
            managed-all) export SA_POLICY_JSON='{"permissions":{"net":{"mode":"allow"},"fs":{"mode":"allow"}}}' ;;
            trusted) export SA_POLICY_ALLOW_ALL=1 ;;
        esac
        ../check "$mode" "$http_port" "$tls_port" "$srv_port1" "$srv_port2"
    )
done
echo "PASS tls-http-resolve-scope all modes"
