# PostgreSQL / MySQL client security checkpoints

## PostgreSQL startup authentication

The native PostgreSQL client now completes startup authentication only after a
SCRAM-SHA-256 exchange and verification of the server's signature. Its
progress value is local to the connection attempt; computing the expected
proof is not the same as receiving and verifying it. Unsupported mechanisms
do not cause the client to send the supplied password or negotiate legacy
MD5/trust. An error occurs before a usable connection handle is published.
The existing public connect argument `ssl_mode != 0` remains unsupported; the
client does not substitute plaintext for a TLS request. SCRAM authenticates
knowledge of a secret but does not encrypt subsequent SQL or result rows;
use an actually authenticated, encrypted transport for that requirement.

This is an intentional compatibility change for servers configured to use
trust/password/MD5 instead of SCRAM. No server configuration or credentials are
changed here. The standalone MD5 vector helper is not a negotiated auth path.

The client-final message takes one allocation, owned by the frame writer.
The client clears the salted password and transient SCRAM keys when deriving
that frame, the frame and write scratch when sending it, and its expected
server proof on verification or authentication exit. The public test vector
checks the exact frame, the regular server proof and retained state using
an in-memory writer. This does not wipe the caller's input, erase OS or
compiler copies, or establish an encrypted connection.

Re-run named, ordinary offline tests with Zig 0.17.0, an owned scratch/cache,
and the real runtime sources:

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/runtime/sa_pg.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'pg authenticated readiness' --test-filter 'pg transient SCRAM'
zig test -OReleaseSafe --dep sio -Mroot=src/runtime/sa_pg_test.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'pg scram-sha-256 client final and server verify'
zig build --search-prefix "$SA_NATIVE_DEPENDENCIES" -j2 -Doptimize=ReleaseSafe -Dllvm=false sa-std-shared
```

The optional search prefix supplies the existing native ICU link libraries when they are not installed in a standard development path. A run reporting zero selected tests is not a pass.

These tests check the regular cryptographic vector and the readiness invariant,
not a live DB, TLS implementation, or a hostile handshake.

## Native SQL connect preflight

Both connectors now present the host's network gate with the requested host,
effective port and **connect** direction before DNS, socket creation, handshake
or secret transmission. A missing policy context is not permission; a listener
grant is not a connect grant. The authorization is for an attempt to the named
endpoint, not an attestation of an IP after DNS, a successful connection, or an
authenticated channel. This does not sandbox arbitrary third-party/native
drivers. Authentication data is not included in the policy resource.

| Entry | Plain TCP request | Secure transport requested |
|---|---|---|
| `sa_pg_connect` | Effective port 5432 if 0. Permission denial: 10. | Nonzero `ssl_mode`: 8 (unsupported). |
| `sa_mysql_connect` | Existing legacy plain TCP API. Permission denial: -105. | The legacy signature has no way to request TLS. |
| `sa_mysql_connect_with_transport` | Mode 0 explicitly selects the legacy transport; same gate. | Nonzero mode: -106 (unsupported), no plaintext fallback. |

All refusals listed above write a zero handle; unsupported secure modes do not
consume a network grant. Programs requiring authenticated encryption must not
select plain TCP. This is **not** a TLS implementation and does not change
MySQL's existing scramble mechanisms. It does not certify other clients,
compiled-in plugins, Windows, or any live server configuration.

After building the same runtime as above, run both the named policy unit and
the dynamic ABI check. Set your existing loader path if needed for ICU.

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/runtime/test_db_client_authority.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'SQL client preflight checks'
python3 tests/check_db_client_preflight.py zig-out/lib/libsa_std.so
```

The native Linux ReleaseSafe build ran all four build steps. The named test
checks one allowed destination, two refused destinations/directions, and
unchanged grant count on unsupported transport. The real shared-library check
exercises five refusal/unsupported rows and their actual return codes. Neither
test attempts a network connection or claims a successful login.

## MySQL v1 session boundary

Both connection entry points now keep the connection diagnostic-only until
the login exchange returns success. Failure after allocation still hands the
caller a handle for the original error accessors and close; the stream is
closed before return. This is different from a normal SQL statement error
on a connected session. A preflight refusal still gives a zero handle.

The login writer reserves space for the complete packet before copying its
response. It clears its packet, temporary proof material and connection
write buffer before waiting for the next authentication message. The
caller owns the input password. This is not wire encryption or a claim
about every internal copy made by the compiler, OS or crypto implementation.

The two loopback cases use an ephemeral listener and grant only that
endpoint within each test. No live MySQL instance or real account is used.

```sh
for mode in Debug ReleaseSafe; do
  zig test -O "$mode" --dep sio -Mroot=src/runtime/sa_mysql_client.zig -O "$mode" -Msio=src/sa_io.zig -lc --test-filter 'mysql client ' --test-filter 'scramble known vector'
done
```

## Private Linux PostgreSQL connection with required TLS

`sa_pg.zig:connectVerified` is internal Zig code, not a new exported symbol,
SLA import, or interpretation of any public `ssl_mode`. Only a trusted native
owner can choose the independent DER root (one currently valid self-signed
CA) for this path. It accepts a DNS name, not an IP address, and uses the
same name for the existing connect gate, dial, SNI and peer verification.
The gate runs before name resolution or I/O. This path does not consult a
global CA list, supply a name override, or enable unverifiable sessions.

The only pre-TLS PG request is SSLRequest on that socket. An unsupported
upgrade, identity mismatch or untrusted chain stops before startup. After
the TLS handshake the same PG startup and server-verified SCRAM state machine,
queries, replies and Terminate use TLS. An ordinary SQL handle is registered
only after startup completes. The original public ABI still rejects nonzero
modes. This is not a live database, general PKI, other-platform or MySQL TLS
acceptance result.

Reproduce on Linux (Zig 0.17, Python 3, OpenSSL; `work` is an existing owned
scratch directory). Each run creates fresh local test CA material, removes
it at the end, and only listens on ephemeral IPv4 loopback ports.

```sh
for mode in Debug ReleaseSafe; do
  zig build-exe -O "$mode" --dep sio -Mroot=src/runtime/test_db_pg_verified.zig \
    -O "$mode" -Msio=src/sa_io.zig -lc -femit-bin="$work/pg-verified-$mode"
  python3 -B tests/check_pg_verified.py "$work/pg-verified-$mode" --scratch "$work"
done
```

The five checks cover no connect permission, normal server refusal of TLS,
a different DNS name, a different CA, and a verified session with the
original synthetic SCRAM vector, a one-row query and orderly close. The
test does not connect to a real service or use a live account.
