# CONTRACT-MEMCPY-20261217

Memcpy/memmove destination constant establishment (muse 59165,
baseline 49dbd269 contract-constcredit-20261217). A memcpy/memmove
destination established nothing: the source pointee constant was
not tracked (registered residual since contract-constcredit-
20261217).

## Shape

All credited values are provable in scan order; a value that is
not proven establishes nothing and the subject taints exactly as
before.

- Pointee constant table: a direct write-through establishment
  at offset +0 (store/atomic_store of a resolvable constant,
  memset zero covering the contract width, memcpy/memmove from
  a proven source) records the destination name's pointee value
  for this scan. The entry is forgotten when the name is mutated
  (any write-through naming it or a borrow alias of it, including
  a disjoint-looking alias write), rebound by assignment,
  consumed by move/release, or handed to a call as an argument.
  The table is per scan like the local-constant table: a CFG
  path scan sees only establishments on that path, and credit
  issuance stays gated on a straight-line (or single-path) scan,
  so a branch-arm establishment in the linear fallback never
  credits. A disjoint positive-offset store neither establishes
  nor forgets the pointee value at offset +0.
- Memcpy/memmove establishment: `memcpy dst, src, <len>` /
  `memmove dst, src, <len>` with destination and source offsets
  absent or +0, a resolvable-constant length covering the
  contract width (4 bytes i32, 8 bytes i64), and a source name
  whose pointee constant is proven in this scan establishes that
  value for the destination subject, and records it as the
  destination's pointee constant when the destination is a
  direct name (chained copies propagate). A self memcpy keeps
  its proven pointee value.
- A borrow-alias source reads the aliased slot, not the proven
  pointee, so it establishes nothing. A scalar local constant is
  not a pointee proof. A write through a borrow-alias
  destination credits the aliased root subject (the slot value)
  but records no pointee constant for the root. A short or
  unknown length, a non-zero source or destination offset, an
  unknown source, and a source overwritten or handed to a call
  since establishment establish nothing.

True nesting, siblings, plain @invariant(P), @invariant(LABEL,
P), enclosing determination, the call site, exit/zero-iteration
full-ensures obligations, and the linear fallback (more than
four back edges, try/early_return/panic, unresolvable targets,
over path/instruction caps) are unchanged. Strict subset and
provisional codes (2100/2101/2102/2103/2108/2111) unchanged; no
attributes and no summaries = zero change. Main-mode facts still
only invalidate on a memcpy destination; establishment credit
is body-mode ensures re-establishment, as with store/memset
credit.

Implementation: free_annotated_slice.zig pointee_consts table in
checkContractOnce (establishment read before the destination's
own entry is forgotten, forgotten on mutation/rebinding/
consumption/call-argument use, recorded only for direct-name
destinations), memCopyValue source/length parsing, and
constWriteValue memcpy/memmove arm.

## Probes

17 cases in contract_probe_root (contract_memcpy_probe.zig):
memcpy and memmove from a store-established source, memcpy from
a memset-zero source, chained memcpy, length via a local
constant, self memcpy, atomic_store-established source, and a
borrow-alias destination crediting the root subject pass; a
short length, a source overwritten with an unknown value, a
source memset non-zero after establishment, a negative source
value, a source offset, a destination offset, a scalar local
constant source, a borrow-alias source, and a source handed to
a call trap E2101. Fail-before on 49dbd269: the eight positive
cases over-rejected (8 FAIL, 636/644, baseline 627 intact; the
destination-alias probe was renamed x to n after the checkpoint
because the harness fact name collided, fail-before re-verified
for the renamed shape). Pass-after 17/17, probe root 644/644
(627 + 17).

## Registered, not in this segment

- A borrow-alias source establishes nothing even when the
  aliased slot value is proven by an alias write (slot-value
  tracking is not a pointee proof); a memcpy destination at a
  disjoint offset still taints (disjoint preservation covers
  store/atomic_store only).
- Memset non-zero byte establishes nothing; subject-relative
  arithmetic re-establish and other operators over-reject; a
  pointee or local constant established before a loop head is
  not visible inside preservation/exit segment scans (per-scan
  tables).
- Interval containment is still required alongside dominance
  for enclosing determination; dominance alone as the
  determination is a precision widening for a later ruling.
- More than four back edges, try/early_return/panic bodies,
  over path/instruction caps, and unresolvable branch targets
  keep the conservative linear scan.
- Head-pass entry facts include @requires alongside the
  ensures and invariant hypothesis; a requires predicate over a
  subject the body rewrites is assumed preserved at loop heads
  (carried assumption, not re-examined here).
- Nested ptr delegation shape traps at the body layer
  (memory_leak) before any contract check.
- Programmatic summaries for functions with no body in the
  stream (external callees) trap E2103; an external-summary
  trust surface needs its own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first
  summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding
  rejected at the body layer, multi-function global merge
  conservatism carried from earlier segments. Distinct subject
  names are treated as distinct storage, as before.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
