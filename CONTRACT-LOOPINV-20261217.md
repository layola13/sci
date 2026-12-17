# CONTRACT-LOOPINV-20261217

Loop-invariant callee body re-verification (muse 58677, baseline
9b08c6ae contract-cfgbody-20261217).

## Shape

In body mode (callee summary re-verification), a body with exactly
one back edge (a branch/jump target at or before the instruction)
is now checked by induction with the bound @ensures as the loop
invariant, the invariant point at the back-edge instruction. The
path enumeration runs three passes and each recorded segment goes
through the existing registry path scan:

- zero-iteration (acyclic) paths: entry to a return (or
  fallthrough) without crossing the back edge, @requires entry
  facts, bound @ensures obligations, `ret` bound at that return —
  exactly the cfgbody path semantics;
- establishment segments: entry to the first reach of the
  back-edge instruction, @requires entry facts, @ensures
  obligations with ret atoms excluded (no return is reached);
- preservation segment: back-edge target (loop head) back to the
  back-edge instruction, @requires+@ensures (ret atoms excluded)
  as entry facts — the invariant hypothesis — and @ensures
  obligations with ret atoms excluded;
- exit paths: loop head to a return (or fallthrough) without
  crossing the back edge, @requires+@ensures (ret atoms excluded)
  as entry facts, full @ensures obligations, `ret` bound at that
  return.

A segment that does not discharge traps loudly with the existing
provisional codes (unproven ensures E2101, stale exact fact E2108,
contradictory facts E2100, unbindable ret E2103). Per segment the
cfgbody credit rules apply unchanged: a constant store/assignment
through an ensures subject or a summarized nested call whose
ensures mention the subject re-establishes it (clearing taint on
that segment), any other mutation taints it for the rest of the
segment, requires facts preserved along a segment prove the
ensures, move/release consumption is not a value mutation in body
mode.

Conservative fallback unchanged: more than one back edge (nested
loops), try/early_return/panic, an unresolvable branch target
reached by the walk, more than 64 recorded paths/segments, or
more than 4096 instructions uses the reverify linear scan (taint
never clears, no credit in a control-flow body). The fallback
over-rejects loudly; it never silently accepts. Acyclic bodies
enumerate exactly as in the cfgbody segment. Main mode, strict
subset, and provisional codes (2100/2101/2102/2103/2108/2111)
unchanged; no attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig enumerateCfgPaths
pre-scans back edges and, for exactly one, runs CfgWalk in
entry/preserve/exit modes recording CfgPath kinds
acyclic/establish/preserve/exit; checkContract adjusts entry
facts and obligations per kind (ensures_no_ret, invariant_facts).
Each summary is still re-verified once; recursion consults the
summary as before.

## Probes

11 cases in contract_probe_root (contract_loopinv_probe.zig):
establish/preserve/exit passes; store at loop head with br back
edge passes; invariant not established E2101; preserve breaks
invariant E2101; preserve one arm breaks E2101; exit falsifies
ensures E2101; requires preserved zero-iteration passes; nested
loop stays conservative E2101; mixed ret+subject ensures passes;
preserve via nested summarized call passes; second subject
preserve breaks E2101. The cfgbody loop probe now passes via the
invariant check (expectation updated in place). Fail-before on
9b08c6ae: 5 FAIL (loud over-rejects), 6 regression OK.
Pass-after 11/11, probe root 558/558 (547 + 11).

## Registered, not in this segment

- Nested loops (more than one back edge) keep the conservative
  linear scan: an honest nested-loop callee over-rejects loudly.
  Same for try/early_return/panic bodies, bodies over the
  path/instruction caps, and unresolvable branch targets reached
  by the walk.
- The invariant is exactly the bound @ensures (ret atoms
  excluded in establishment/preservation); a callee whose loop
  needs a stronger invariant than its ensures (for example a
  local rebuilt each iteration that the exit return depends on)
  over-rejects. A user-written invariant surface needs its own
  ruling.
- A return inside the loop body is checked on the entry pass
  (first iteration, same body segment); the preservation pass
  truncates at it. Exit paths start at the loop head, so an exit
  segment may re-traverse body instructions before the back-edge
  instruction under the invariant hypothesis.
- Constant-write credit still covers store/atomic_store at offset
  +0 and plain constant assignment only; memset/memcpy
  destinations, non-zero offsets, arithmetic re-establish
  (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape (`call @inner(p)` inside outer)
  traps at the body layer (memory_leak) before any contract
  check; nested credit is probed via a scalar subject instead.
- Programmatic summaries for functions with no body in the stream
  (external callees) trap E2103; an external-summary trust surface
  needs its own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding rejected
  at the body layer, multi-function global merge conservatism
  carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
