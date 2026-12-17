# CONTRACT-CONSTCREDIT-20261217

Constant-write credit expansion (muse 59032, baseline 7993651f
contract-dominator-20261217). Credit covered store/atomic_store
at offset +0 with a literal value and plain constant assignment
only; memset destinations, non-zero offsets, arithmetic
re-establish (add/sub) and ret via a local constant over-rejected
(registered residual since contract-reverify-20261217).

## Shape

All credited values are provable in scan order; a value that is
not proven establishes nothing and the subject taints exactly as
before.

- Resolvable constant: an integer literal, or a local name bound
  to a resolvable constant by a plain assignment earlier in the
  same scan and not mutated or handed to a call since. The table
  is per scan: a CFG path scan sees only assignments on that
  path, and credit stays gated on a straight-line (or
  single-path) scan, so a branch-arm assignment in the linear
  fallback never credits. A self-referential right-hand side
  never resolves through the name being bound.
- Arithmetic re-establish: `name = add <const>, <const>` and
  `name = sub <const>, <const>` over resolvable operands credit
  the wrapped (contract-width) result. Other operators and
  non-constant operands establish nothing.
- Local-constant propagation: assignment or store/atomic_store
  from a resolvable local constant credits that value; returning
  such a name issues name == const alongside the ret binding in
  a straight-line (or single-path) scan, so ensures over ret
  discharge against the actual value.
- Memset zero: `memset name, 0, <len>` with len covering the
  contract width (4 bytes i32, 8 bytes i64; byte and len
  resolvable constants) establishes zero. A non-zero byte or a
  short length establishes nothing.
- Store suffixes: a store/atomic_store value may carry an
  `as <type>` suffix and/or an atomic ordering word. Any other
  trailing junk establishes nothing.
- Disjoint offset preservation: a store/atomic_store at a
  positive offset at or past the subject width writes bytes
  disjoint from the subject value at offset +0, so it neither
  establishes nor destroys the subject -- no credit and no
  invalidation/taint, in main and body mode alike. Overlapping
  and negative offsets keep the conservative mutation treatment
  (the store width is not parsed, so a negative offset is never
  proven disjoint).
- A memcpy/memmove destination establishes nothing: the source
  value is not a proven constant.

True nesting, siblings, plain @invariant(P), @invariant(LABEL,
P), enclosing determination, the call site, exit/zero-iteration
full-ensures obligations, and the linear fallback (more than
four back edges, try/early_return/panic, unresolvable targets,
over path/instruction caps) are unchanged. Strict subset and
provisional codes (2100/2101/2102/2103/2108/2111) unchanged; no
attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig LocalConst table in
checkContractOnce (recorded after mutation handling, forgotten
on mutation and call-argument use), parseConstOperand /
parseConstExpr / parseStoreValue / writeThroughOffset /
disjointOffsetStore, constWriteValue over resolvable constants
with the memset-zero form, and ret-via-local-constant issuance
at the ret binding. Straight-line detection now also runs in
main mode (it gates only the ret issuance there).

## Probes

15 cases in contract_probe_root
(contract_constcredit_probe.zig): add of constants, sub of
constants, assignment from a local constant, store from a local
constant, arithmetic via a local constant, memset zero over the
width establishing zero, store value with an as-type suffix, ret
via a local constant, and a disjoint positive-offset store
preserving the subject pass; a short memset (E2101), an
overlapping offset store (E2108), a mutated intermediate
(E2101), arithmetic with an unknown operand (E2101), a memcpy
destination (E2101) and sub to a negative value violating the
ensures (E2101) trap. Fail-before on 7993651f: the nine
positive cases over-rejected (9 FAIL, 618/627, baseline 612
intact). Pass-after 15/15, probe root 627/627 (612 + 15).

## Registered, not in this segment

- Memcpy/memmove destinations establish nothing (source pointee
  constants are not tracked); a non-zero memset byte establishes
  nothing (the replicated-byte value is width/length dependent).
- Negative-offset stores are never proven disjoint (store width
  not parsed); disjoint preservation covers store/atomic_store
  only, not memset/memcpy destinations at a disjoint offset.
- Arithmetic credit covers add/sub of resolvable constants only;
  a subject-relative re-establish (`n = add n, 1` preserving a
  bound) and other operators over-reject.
- A local constant bound before a loop head is not visible
  inside preservation/exit segment scans (per-scan table), so
  credit through it inside the loop over-rejects.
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
  conservatism carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
