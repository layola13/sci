# CONTRACT-OTHERLOOP-20261217

Other-loop invariant atoms on a segment (muse 58907, baseline
6a62d0b0 contract-perloop-20261217; the @invariant(LABEL, P)
form is adopted, muse 58907). Per-loop segments neither owed nor
assumed other loops' atoms, so an exit proof needing an enclosing
loop's invariant and an inner establishment needing the outer
hypothesis over-rejected loudly.

## Shape

A loop head's interval is [head label instruction, last back-edge
instruction targeting it], the same head definition
enumerateCfgPaths uses. When one head's interval strictly
contains another's, the enclosing head's bound atoms join the
enclosed head's segments on both sides:

- segments starting at the enclosed head (preservation and exit)
  assume the enclosing atoms on top of requires + ensures (ret
  excluded) + plain @invariant + the enclosed head's own atoms;
- segments ending at a back edge to the enclosed head
  (establishment and preservation) owe the enclosing atoms on
  top of the ensures (ret excluded) + plain @invariant + the
  enclosed head's own atoms.

Assumption is paired with obligation: the enclosing invariant
must hold at enclosed head arrivals and be preserved across
enclosed iterations, so an exit segment may use it and an inner
establishment may use the outer hypothesis, but no atom is ever
assumed without a covering establishment/preservation segment.
The discipline this adds: an enclosing invariant established only
after the enclosed loop in the enclosing body, or destroyed
inside the enclosed loop and rebuilt after it, now traps loudly
instead of passing -- it does not hold at enclosed head
arrivals, so it cannot be assumed there. Nesting is transitive
(three levels: the innermost segment assumes and owes both
enclosing heads' atoms). Sibling loops -- neither interval
contains the other, including overlapping but unnested
intervals -- neither owe nor assume each other's atoms, exactly
the per-loop behavior. Exit and zero-iteration obligations stay
the full ensures; the call site is unchanged (other-loop atoms
are internal propositions, never issued to the caller); plain
@invariant(P) still applies at every back edge; the linear
fallback (more than four back edges, try/early_return/panic,
unresolvable targets, over path/instruction caps) still owes
every invariant atom. No per-loop invariant, main mode, strict
subset, and provisional codes (2100/2101/2102/2103/2108/2111)
unchanged; no attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig loopHeadIntervals /
headEncloses / appendLoopAtomsWithEnclosing, checkContract
per-segment obligation/fact atom selection including enclosing
heads (each label once per segment list).

## Probes

8 cases in contract_probe_root (contract_otherloop_probe.zig):
exit needing the outer invariant passes; outer invariant
destroyed inside the inner loop with exit returning its subject
traps E2101; outer invariant not preserved across an inner
iteration traps E2101; sibling inner establishment needing the
outer assumption passes; sibling top-level loops assume nothing
traps E2101; three-level exit needing the grandparent invariant
passes; inner establishment from the outer head passes; outer
invariant established only after the inner loop traps E2101.
Fail-before on 6a62d0b0: the three honest assumption cases
over-rejected E2101 and the two discipline cases passed silently
(5 FAIL, 598/603, baseline 595 intact). Pass-after 8/8, probe
root 603/603 (595 + 8).

## Registered, not in this segment

- Enclosure is syntactic interval containment; a loop entered by
  a jump from outside its enclosing interval still gets the
  enclosing assumption on its head segments, with first-arrival
  routes covered by the entry/enclosing-head segments that pass
  through it -- no dominator analysis.
- An enclosing invariant established only after the enclosed
  loop, or destroyed inside it and rebuilt after it, traps: the
  enclosing invariant must hold at enclosed head arrivals.
- More than four back edges, try/early_return/panic bodies, over
  path/instruction caps, and unresolvable branch targets keep
  the conservative linear scan.
- Head-pass entry facts include @requires alongside the ensures
  and invariant hypothesis, as in loopinv/nestloop/userinv/
  perloop; a requires predicate over a subject the body rewrites
  is assumed preserved at loop heads (carried assumption, not
  re-examined here).
- Constant-write credit still covers store/atomic_store at
  offset +0 and plain constant assignment only; memset/memcpy
  destinations, non-zero offsets, arithmetic re-establish
  (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape traps at the body layer
  (memory_leak) before any contract check.
- Programmatic summaries for functions with no body in the stream
  (external callees) trap E2103, with or without invariant
  atoms; an external-summary trust surface needs its own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding rejected
  at the body layer, multi-function global merge conservatism
  carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
