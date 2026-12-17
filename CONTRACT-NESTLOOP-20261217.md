# CONTRACT-NESTLOOP-20261217

Nested-loop multi-back-edge invariant callee body re-verification
(muse 58742, baseline dad28c47 contract-loopinv-20261217).

## Shape

In body mode (callee summary re-verification), a body with up to
four back edges (branch/jump targets at or before the instruction)
is now checked by induction with the bound @ensures as the loop
invariant at every back-edge instruction. The path enumeration
runs an entry pass plus one head pass per distinct back-edge
target, and each recorded segment goes through the existing
registry path scan:

- entry pass from the body entry: reaching a back-edge
  instruction records an establishment segment (@requires entry
  facts, @ensures obligations with ret atoms excluded) and
  continues only along the non-back-edge forward target (a jmp
  back edge ends the path); reaching a return (or fallthrough)
  records a zero-iteration acyclic path (@requires entry facts,
  full @ensures obligations, `ret` bound at that return) —
  exactly the cfgbody path semantics;
- head pass from each distinct back-edge target: reaching a
  back-edge instruction records a preservation segment
  (@requires+@ensures with ret atoms excluded as entry facts —
  the invariant hypothesis — and @ensures obligations with ret
  atoms excluded) and continues along the forward target;
  reaching a return (or fallthrough) records an exit path
  (@requires+@ensures entry facts, full @ensures obligations,
  `ret` bound at that return).

A recorded segment may traverse an inner loop's back-edge
instruction on its way to an outer one; the segment scan treats
branch/jump instructions as non-mutating, and every segment
obligation is the ensures itself, so establishment of an outer
back edge after inner iterations is covered by the inner head
pass segments (preservation at the inner back edge, exit from
the inner head under the invariant hypothesis) rather than by
the entry segment alone. A segment that does not discharge traps
loudly with the existing provisional codes (unproven ensures
E2101, stale exact fact E2108, contradictory facts E2100,
unbindable ret E2103). Per segment the cfgbody credit rules apply
unchanged: a constant store/assignment through an ensures subject
or a summarized nested call whose ensures mention the subject
re-establishes it (clearing taint on that segment), any other
mutation taints it for the rest of the segment, requires facts
preserved along a segment prove the ensures, move/release
consumption is not a value mutation in body mode.

Conservative fallback unchanged: more than four back edges,
try/early_return/panic, an unresolvable branch target reached by
the walk, more than 64 recorded paths/segments, or more than
4096 instructions uses the reverify linear scan (taint never
clears, no credit in a control-flow body). The fallback
over-rejects loudly; it never silently accepts. Acyclic and
single-back-edge bodies enumerate as in the cfgbody/loopinv
segments (the loopinv preservation/exit passes merge into the
single head pass, recording the same segment set). Main mode,
strict subset, and provisional codes (2100/2101/2102/2103/2108/
2111) unchanged; no attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig enumerateCfgPaths
pre-scans back-edge instructions and distinct heads (cap
max_back_edges = 4) and runs CfgWalk in entry/head modes;
checkContract adjusts entry facts and obligations per CfgPath
kind as before. Each summary is still re-verified once;
recursion consults the summary as before.

## Probes

11 cases in contract_probe_root (contract_nestloop_probe.zig):
two-level honest passes; inner breaks invariant E2101; outer
preserve breaks E2101; inner zero iteration passes; exit
falsifies ensures E2101; same head two back edges passes;
three-level honest passes; inner one arm breaks E2101; mixed
ret+subject ensures passes; over back-edge cap (five back edges)
stays conservative E2101; requires preserved zero iteration
passes. The loopinv nested-loop probe now passes via the
multi-back-edge induction (expectation updated in place).
Fail-before on dad28c47: 6 FAIL (loud over-rejects), 5
regression OK. Pass-after 11/11, probe root 569/569 (558 + 11).

## Registered, not in this segment

- More than four back edges keeps the conservative linear scan:
  an honest callee over the cap over-rejects loudly. Same for
  try/early_return/panic bodies, bodies over the path/instruction
  caps, and unresolvable branch targets reached by the walk.
- The invariant is exactly the bound @ensures (ret atoms
  excluded in establishment/preservation); a callee whose loop
  needs a stronger invariant than its ensures (for example a
  local rebuilt each iteration that the exit return depends on)
  over-rejects. A user-written invariant surface needs its own
  ruling.
- Head-pass entry facts include @requires alongside the ensures
  hypothesis, as in the loopinv segment; a requires predicate
  over a subject the body rewrites is assumed preserved at loop
  heads (carried assumption, not re-examined here).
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
