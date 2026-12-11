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

Re-run named, ordinary offline tests with Zig 0.17.0, an owned scratch/cache,
and the real runtime sources:

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/runtime/sa_pg.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'pg authenticated readiness'
zig test -OReleaseSafe --dep sio -Mroot=src/runtime/sa_pg_test.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'pg scram-sha-256 client final and server verify'
zig build --search-prefix "$SA_NATIVE_DEPENDENCIES" -j2 -Doptimize=ReleaseSafe -Dllvm=false sa-std-shared
```

The optional search prefix supplies the existing native ICU link libraries when they are not installed in a standard development path. A run reporting zero selected tests is not a pass.

These tests check the regular cryptographic vector and the readiness invariant,
not a live DB, TLS implementation, or a hostile handshake.
