# CONTRACT-MEMSET-20261217

Memset non-zero byte constant establishment (muse 59261,
baseline 36577f34 contract-memcpy-20261217). A memset with a
non-zero byte established nothing (registered residual since
contract-constcredit-20261217); only memset zero covering the
contract width established zero.

## Shape

All credited values are provable in scan order; a value that is
not proven establishes nothing and the subject taints exactly as
before.

- Memset establishment: `memset dst, <byte>, <len>` with
  destination offset absent or +0, a resolvable-constant byte
  (integer literal or local name bound to a constant in this
  scan), and a resolvable-constant length covering the contract
  width (4 bytes i32, 8 bytes i64) establishes the byte repeated
  across the width, signed-wrapped like the machine value it
  models. The byte operand truncates to its low 8 bits, as in
  the llvm.memset intrinsic the SA memset primitive lowers to:
  byte 257 establishes the byte-1 value, byte -1 establishes -1
  at either width. A length past the width still establishes; a
  short length, an unknown byte, and a non-zero destination
  offset establish nothing.
- The established value flows through the same paths as the
  memset-zero value it generalizes: a direct-name destination
  records it as the pointee constant for this scan (a later
  memcpy/memmove from that name establishes it, chained copies
  propagate), a borrow-alias destination credits the aliased
  root subject but records no pointee constant for the root,
  and a memset establishing a value that falsifies the ensures
  traps on that path exactly like a falsifying store.
- Main-mode facts still only invalidate on a memset
  destination; establishment credit is body-mode ensures
  re-establishment, as with store/memcpy credit.

True nesting, siblings, plain @invariant(P), @invariant(LABEL,
P), enclosing determination, the call site, exit/zero-iteration
full-ensures obligations, and the linear fallback (more than
four back edges, try/early_return/panic, unresolvable targets,
over path/instruction caps) are unchanged. Strict subset and
provisional codes (2100/2101/2102/2103/2108/2111) unchanged; no
attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig constWriteValue memset
arm (byte/length resolvable-constant parsing already present for
the zero case; the byte != 0 rejection is replaced by low-8-bit
truncation, width repetition, and signed wrap).

One pre-existing probe encoded the old residual and was updated
in the checkpoint commit: contract_memcpy_probe "source memset
nonzero after establishment E2101" (ensures p >= 0) is now
"source memset nonzero overwrites proven value E2101" (ensures
p == 5): the memset now establishes the repeated-byte value on
the source, the memcpy credits it, and it falsifies p == 5. It
traps E2101 on both the baseline (nothing established) and
after this segment (falsifying value established).

## Probes

16 cases in contract_probe_root (contract_memset_probe.zig):
byte 1, byte 127, byte -1, and byte 257 (truncation) over the
i64 width, byte and length via local constants, byte 1 and
byte -1 over the i32 width, a length past the i32 width,
memcpy from a memset non-zero source, and a borrow-alias
destination crediting the root subject pass with exact-value
ensures; a short i64 length, a short i32 length, an unknown
byte, a destination offset, and a falsifying byte on one
branch arm trap E2101. Fail-before on 36577f34: the eleven
positive cases over-rejected (11 FAIL, 649/660, baseline 644
intact; the falsifying-arm case traps on both sides, before
because nothing is established, after because the established
value falsifies the ensures).
Pass-after 16/16, probe root 660/660 (644 + 16).

## Registered, not in this segment

- A borrow-alias source establishes nothing even when the
  aliased slot value is proven by an alias write (slot-value
  tracking is not a pointee proof); a memcpy destination at a
  disjoint offset still taints (disjoint preservation covers
  store/atomic_store only).
- Subject-relative arithmetic re-establish and other operators
  over-reject; a pointee or local constant established before a
  loop head is not visible inside preservation/exit segment
  scans (per-scan tables).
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
