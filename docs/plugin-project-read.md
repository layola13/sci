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

## Optional v1 operation 8: publish one generated .sai

`project_publish_interface` takes a single project-root filename and generated
interface bytes. Both manifest *create* and *write* plus the host's write grant
for the destination must hold. Replacing a previous entry also needs a manifest
*delete* grant; without it, an existing file remains unchanged. The supplied
name cannot select a parent or another filesystem. No FD is exposed.

The trusted broker opens an unnamed regular file using Linux O_TMPFILE in the
pinned directory, writes it completely and syncs it. A kernel link creates a
new destination without overwrite. To replace a permitted existing directory
entry, the broker publishes the already complete inode under a random exclusive
staging name and renames it in that same directory. It never opens the existing
destination for writing. Outputs are private (mode 0600, subject to umask); this
is intentionally not an ACL/ownership preserving general file editor. After
publication it syncs the directory, and returns a distinct *uncertain* outcome
if it cannot confirm that barrier. No fallback to cwd, truncation, or ambient
path reopening occurs. A supported filesystem/kernel with O_TMPFILE, linkat and
directory fsync is required. An in-process native plugin is still trusted code,
not isolated from arbitrary OS calls.

Named test: build as above, substituting `--test-filter 'scoped interface
publication'`. The ordinary test covers the individual broker grants, create,
unchanged file on denied replacement, permitted replacement, an excluded
filename, and output still reaching the originally bound project after a
directory relocation. The DB repository separately exercises the actual CLI.

## Optional v1 operation 9: create a new, native DB catalog

`project_create_table` is a **create-only**, Linux operation for one new, direct-child
ASCII table name (1–128 bytes). It never exposes the directory FD. The host derives
all seven leaf names; every label must pass both the plugin-manifest and command
host policies *before* touching storage. Read: `NAME.sadb-schema`, `NAME.meta`,
`NAME.wal` (the latter two check for existing storage). Write and create:
`NAME.write.lock`, `NAME.sai`, `NAME.meta.0`, `NAME.manifest`. Neither caller
text paths nor a delete grant can substitute another name or allow replacement.
Existing storage/lock/interface is refused; a loose matching schema is the input.

The host verifies the canonical initial manifest, empty version-0 catalog header,
metadata digest and source identity-by-content. It prepares private, file-synced
0600 objects in the live directory; the regular `.write.lock` is exclusively
locked **before** it is linked by its final name. New links never replace existing
objects. Interface + metadata names are directory-synced before the manifest is
linked. The manifest is the last publication point; the directory is synced again
and the names are compared to the retained objects before reporting confirmation.

The operation is not an atomic rename of all four names: if a failure follows the
first visible link the conservative status is **unconfirmed**. Ancillary files can
remain even without a live catalog. Do not blindly retry, remove files, or infer
rollback. No in-process native sandbox, generic DML authority, application-wide
confinement, connection to a service, or physical power-loss recovery is implied.
The broker uses an invocation-scoped arena for temporary labels and catalog bytes.

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/test_db_project_read.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'managed DB first creation'
zig build -j2 -Doptimize=ReleaseSmall -Dllvm=false sa-cli-compile --summary all
```

The named case ran, the actual host build was 3/3. From the installed DB plugin,
8 missing-grant cases left all files unchanged, an old host refused opcode 9,
and two normal competing first creators received only one confirmation. The new
catalog was opened and used by independent native business transactions in the
companion plugin test `verification/check_managed_create_cli.py`.

## Conditional native DB append (operation 10; Linux x86-64 verified)

A managed DB plugin proposes exactly one complete native WAL INSERT on a plain,
unindexed integer table. The broker copies the proposal, derives nine table
leaves and checks caller and plugin grants before any mutation. The same pinned
regular writer lock as the native engine protects rereading manifest, metadata,
the existing WAL bytes and recovery guards. Missing, changed or unsupported views
are not accepted as an empty WAL. Records are length/CRC checked and the
proposed row must advance the actual tip exactly once. The 1 MiB WAL bound
includes the new frame. The broker prepublishes the table notification, writes
and synchronizes the WAL and directory, and confirms object identities before
returning the new row count and epoch. A possible publication without final
confirmation is uncertain (no receipt, not rollback); a busy/stale refused
proposal was not published. A notification may advance without a new row.

The installed client needs read grants on TABLE.manifest, TABLE.meta.E,
TABLE.meta, TABLE.meta.(E+1), TABLE.tx.(E+1).pending, TABLE.tx.(E+1).commit,
TABLE.write.lock, TABLE.wal, TABLE.epoch, plus write grants on the last three.
The capability is operation-specific, does not export descriptors, and does not
grant free-form file access. Indexed, nullable, noninteger, oversized, mixed
or recovery-pending states are outside this step. Cooperative writers only.

```sh
zig test -OReleaseSafe --dep sio -Mroot=src/test_db_project_read.zig -OReleaseSafe -Msio=src/sa_io.zig -lc --test-filter 'two ordinary order plans'
zig build -j2 -Doptimize=ReleaseSmall -Dllvm=false sa-cli-compile --summary all
```

The named two-plan case passed: missing plugin create authority left both leaves
absent; one approved plan committed; a valid plan from the earlier tip was
refused with an empty receipt and identical WAL. The Linux host build passed
3/3. The companion installed-plugin check is
`verification/check_managed_insert_cli.py` in sa_plugin_db. No current managed
read, managed uniqueness, hardware power-loss or general SQL claim follows.

## Current table view (optional operation 11; read-only, Linux)

Under a shared, nonblocking lock on the same pinned table election as writers,
capture a complete WAL (at most 1 MiB) against an expected manifest SHA-256.
The broker verifies the held manifest, its canonical epoch and metadata object
and digest, absence of applicable successor/recovery paths, and the identity
of the lock, manifest, metadata and WAL. A genuinely absent WAL is not a
denial, an unreadable WAL, or a busy lock. No fallback, descriptor, write, or
checkpoint. An undersized buffer gets a size, no prefix; any second attempt
is a new capture against the same manifest. All eight used leaves (operation
10's nine reads except the notification file) require both read gates; no
write permission is needed. This returns a snapshot at capture, not a promise
that no subsequent writer can commit before the caller receives it.

The extended named two-order test above exercises read-only grants, the missing
WAL grant, exclusive writer occupancy, short-buffer no disclosure and the
full valid WAL. The real installed CLI also read before and after a checkpoint
without changing project files; older hosts refused current, not just a
checkpointed miss. General recovery, writer exclusion outside the cooperative
protocol, other operating systems and arbitrary SQL are not claimed.

## Declared order key (optional operation 12)

This is a distinct append request, not an implicit uniqueness promise from
normal operation 10. It requires one specified, actually declared UNIQUE u64
field, an unambiguous matching column, and no other constraint/index shapes.
Under the same exclusive election as operation 10, verify the canonical
current-version persisted index and every segment's key column against their
digests and sizes. A strictly sorted index entry must point to the same actual
key at a distinct in-range physical row; all base rows are accounted for.
Include every already committed row in the bounded contiguous WAL prefix in
the uniqueness set. Only then decide the new key. Both independent read grants
are required for each derived index and key-column leaf; absence does not mean
empty. Refuse unsupported states, including oversized (>65,536 including the
proposal), and verify standard WAL durability before any successful receipt.

A confirmed duplicate is not published (state 6, no count or epoch) and does
not advance the notification. An authorized writer racing on a stale proposal
can instead get a busy/stale refusal. Older hosts never silently accept an
unconstrained append in place of this operation. The installed companion test
`verification/check_managed_unique_order_cli.py` verified both WAL and
checkpointed conflicts, unchanged files on refusal, an ordinary same-ID race
with exactly one confirmation, and explicit refusal on an older host. No raw
descriptor, native-child isolation, arbitrary SQL/index support or hardware
power-loss conclusion follows.

Before extending creation to additional catalogue generations, the original
operation 9 now owns bounded copies of the header's table name, interface,
metadata and manifest. Both validation and subsequent publication consume
that one immutable proposal. Normal caller scratch reuse was checked directly;
the named create-permission unit passed, the Linux SCI host built 3/3, and the
real installed-plugin create test again refused all eight missing grants,
confirmed exactly one of two ordinary concurrent creators, and reopened 256
complete orders. This narrows an ownership boundary; it is not process isolation.

## Fresh catalogue with one declared UNIQUE u64 key (optional operation 13)

This is fresh creation only. It does not edit or upgrade an existing
instance. The broker owns all provided bytes, checks two native metadata
generations, their hashes, ordinary integer columns, a matching u64 key at
its declared physical position, and the exact canonical empty index.
Nine caller+plugin read grants cover the schema, compatibility/WAL/signal
and known first/successor recovery controls; six caller write and plugin
create/write grants cover the lock, interface, both versioned metadata files,
empty index and final manifest. Every policy check precedes publication.
Make each file privately, elect a single creator on the new pinned lock,
link only new entries, sync outputs before the manifest, then sync and confirm
identities. No in-place replacement or suppression of ambiguous publication.
A partial, not fully confirmed result is not permission to try creation again.

Linux installed CLI: each of 15 omitted grants, and a host without operation
13, refused without file changes. Two legitimate creators produced exactly
one confirmation. The resulting real table accepted managed unique writes
and current reads; normal independent reopen matched the reference. The same
logical ID also worked as a second physical column. The prior simple
create path and predeclared-index workflow still ran. No existing-table
index build, cross-table atomicity, or hardware power-loss proof is implied.

## One bounded unique-order transaction (optional operation 14)

Operation 14 accepts 2–64 separately bound rows only in a table with the
declared unique u64 contract from operation 12. It validates one begin, the
exact number of contiguous full row records, and one commit against the
locked durable tip. Treat the already committed WAL prefix separately from
the proposal: a key conflict with the base, prefix, or an earlier proposed row
rejects the *whole* proposal before the notification or any WAL write. Commit
uncertainty is not a rollback and never produces a numeric success receipt.
On success, the row count advances by the whole batch and epoch by one. The
same per-object grants, limits, synchronization and final identity checks
apply. An old host cannot emulate this by issuing several single-row writes.

Actual installed CLI confirmed batches of 2, 2 and 64 rows, with an ordinary
overlapping pair confirming exactly one complete transaction. A losing-only
row never appeared. Independent reopen matched 68 complete rows against
SQLite WAL/FULL with one transaction per submission. See companion
`verification/check_managed_unique_order_cli.py --atomic-batch`; no
cross-table, arbitrary transaction-control, performance or physical-fault
claim is made here.

### Verified historical appends before an object-bound UNIQUE order write (Linux)

A native commit can physically publish rows that were previously acknowledged
in the managed WAL without discarding those older frames. Never treat an old
epoch alone, or a plugin's chosen offset, as proof that a write may continue.
For the bounded unique-u64 single/batch operations, the host elects the original
exclusive table lock and validates the entire WAL's size and SHA-256 against the
request. A structurally suggested historical prefix and the active suffix must
both pass the native v1 append-only CRC, row, transaction and epoch invariants.
For every historical row and every column, the broker independently requests its
read permission, checks its canonical object identity, length and digest, and
compares the bytes at the actual physical row number. Missing permission, a
normal later correction that no longer matches, or an ambiguous order returns
without a business write. A read grant to the indexed ID is not a read grant to
the amount. This does not truncate, checkpoint or repair the log.

Only new suffix keys enter the live WAL set; the original physical unique
index and prospective batch still undergo their independent full checks.
The final state signal, WAL and directory durability barriers and uncertainty
contract are unchanged. Plain/unkeyed writes gain no additional behavior.
These rules assume participants use the same writer lock; no claim about
arbitrary native programs, device power loss or cross-table transactions.

Production CLI check (ReleaseSmall, Linux x86-64, LLVM disabled, 3/3 build):
the installed host SHA-256 was
`4897a300f5ea5d09c93e6109a78fddd623767615eda124fada4fe036fb5c8f6e`.
The paired plugin SHA-256 was
`0d420a718185c420684091727a054c39ceb272beb226978f950a89c9157e41ce`.
Three ordinary cross-process application runs each produced one confirmed
and one explicitly not-published submission for the same order ID. Fresh
state at epoch 7 contained all 9 expected signed orders and matched the
independent shipped Node SQLite 3.46.1 reference. Old/new mixed component
pairs refused the unsupported historical case; the existing 68-row regular
batch still passed with the old plugin on the new host. Re-run the companion
DB project's `verification/check_managed_successor_order.py` with both
installed host/plugin pairs and a fresh owned work directory.
