# Object-bound, one-file project reads in the plugin broker

On Linux, optional broker-v1 opcode 7 (`project_read_leaf`) uses the existing
`BrokerFsReadRequest/Response` layout. Unlike the legacy generic read opcode,
it answers only for one regular file immediately inside the project directory
pinned by the trusted CLI at authorization construction. Missing object or
missing manifest/host read permission means denied, with zero output.
The callback never returns the host's descriptor to the plugin.

The bootstrap uses Linux openat2; a subsequent name lookup stays beneath that
live directory and cannot switch mounts, follow links, or fall back to cwd.
Only an inspected singly-linked regular file is reopened through the host's
trusted procfs. Both FDs remain live and object identities are compared. The
file is limited to 16 MiB; a sufficient buffer gets complete bytes, otherwise
no partial buffer is returned. An absent kernel facility or inaccessible
bound root confers no authority. The ABI is additive; an older host reports
an unsupported opcode, not permission to use a legacy read. This operation does
not promise stable contents under concurrent external writes to the *same*
file, nor does it make an in-process native library, cached binary, FFI, table
storage, output publication, or external paths a sandbox.

Re-run the named ordinary owned-fixture case from an SCI checkout with Zig
0.17.0, using project-owned scratch and cache locations:

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/test_db_project_read.zig \
  -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'project leaf content'
zig build -j2 -Doptimize=ReleaseSmall -Dllvm=false sa-cli-compile
```

The first test exercises the actual broker dispatcher, both grants, unchanged
buffers on denial/insufficient space, the originally opened project after a
normal directory relocation, and a closed grant. The second command builds
the real CLI. The compatible DB plugin independently tests its installed
`sa db init schema --stdout` entry. Non-Linux is unsupported, not a passing
platform. A Unix daemon socket smoke check was unavailable on the validation
runner (`socket(AF_UNIX)` denied); the daemon compatibility change was compiled
in the real host, not runtime-certified by the DB checks.
