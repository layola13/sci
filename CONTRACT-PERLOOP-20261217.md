# CONTRACT-PERLOOP-20261217

Per-loop distinct invariants (muse 58825, baseline d55e5e1d
contract-userinv-20261217). The @invariant spelling is approved
(muse 58825); the per-loop binding form below is not fixed by the
dispatch and is registered for muse ruling.

## Syntax

`@invariant(LABEL, P)` before a called function, alongside
@requires/@ensures/plain @invariant, binds the conjunction P to
the loop whose head is LABEL in the callee body. Comparisons never
contain a comma, so an identifier followed by a comma inside the
parentheses is unambiguously the loop head label. Plain
`@invariant(P)` keeps applying at every back edge
(contract-userinv-20261217 unchanged). Several lines for one label
merge as a conjunction. If a different binding surface is ruled,
only the parser prefix in parseAttrLine changes.

## Shape

During callee body re-verification, with the ensures (ret atoms
excluded) and any plain @invariant as the shared component:

- establishment/preservation segments ending at a back edge owe
  the atoms bound to that back edge's head (both heads when both
  branch targets are back edges) on top of the shared component;
- preservation/exit segments starting at a head assume the atoms
  bound to that head on top of requires + shared component;
- exit and zero-iteration obligations stay the full ensures;
- other loops' atoms are neither owed nor assumed on a segment.

So an inner loop can carry a stronger invariant than the outer
(a local rebuilt each inner iteration, destroyed in the outer
segment, rebuilt before re-entry) and each loop's invariant is
established, preserved, and used at its own head only. The
conservatism is deliberate: an exit proof needing an enclosing
loop's invariant, or an inner establishment needing the outer
invariant hypothesis, over-rejects loudly instead of assuming
atoms across loops. The call site is unchanged: per-loop atoms
are internal propositions, never issued to the caller. Per-loop
subjects get the same constant-write credit and taint treatment
as plain invariant subjects. The linear fallback (more than four
back edges, try/early_return/panic, unresolvable targets, over
path/instruction caps) owes every invariant atom, plain and
per-loop, so it over-rejects an honest per-loop callee exactly
like a plain-invariant one, never silently accepts.

Malformed bindings trap loudly, never silently applied to another
loop: a label that is not a loop head in the callee body (unknown
label, or a label no back edge targets) E2103 at re-verification;
disjunction/ne/malformed atoms E2103; ret inside E2100; an
unbound name E2103; @invariant(LABEL, P) before a function that
is never called, or with no following function, E2103 (callee
body re-verification only, never an entry assumption; a
programmatic contract_loop_invariants in main mode traps the
same). No per-loop invariant = userinv behavior unchanged; main
mode, strict subset, and provisional codes (2100/2101/2102/2103/
2108/2111) unchanged; no attributes and no summaries = zero
change.

Implementation: ContractLoopInvariant,
ContractCalleeSummary.loop_invariants and
VerifyOptions.contract_loop_invariants (reg_state_change.zig);
free_annotated_slice.zig parseAttrLine label prefix, attribute
extraction binding pending per-loop lines to the called function
header, reverifyCalleeSummaries head-label and bound-name checks,
CfgPath head/back labels from enumerateCfgPaths, checkContract
per-segment obligation/fact atom selection and linear-fallback
merge, isEnsuresSubject / constFalsifiesEnsures covering per-loop
subjects.

## Probes

14 cases in contract_probe_root (contract_perloop_probe.zig):
nested distinct invariants honest passes (inner local destroyed
in the outer segment); inner preservation breaks E2101; outer
preservation breaks E2101; inner invariant not established
E2101; unknown loop label E2103; label not a loop head E2103;
ret in per-loop invariant E2100; unbound name E2103; uncalled
function E2103; mixed plain and per-loop passes; exit cannot
prove ensures E2101; disjunctive per-loop invariant E2103; same
label two lines merge passes; inner-only invariant with the
outer loop ensures-only passes. Fail-before on d55e5e1d: the
label form was unparseable (comma inside the atom), so the four
honest cases over-rejected E2103 and five trap cases trapped
E2103 instead of their codes (9 FAIL, 586/595, baseline 581
intact). Pass-after 14/14, probe root 595/595 (581 + 14).

## Registered, not in this segment

- The @invariant(LABEL, P) binding form awaits muse ruling (the
  @invariant spelling itself is approved, muse 58825).
- Segments neither owe nor assume other loops' atoms: exit
  proofs needing an enclosing invariant and inner establishment
  needing the outer hypothesis over-reject.
- More than four back edges, try/early_return/panic bodies, over
  path/instruction caps, and unresolvable branch targets keep the
  conservative linear scan; an honest per-loop callee there
  over-rejects loudly.
- Head-pass entry facts include @requires alongside the ensures
  and invariant hypothesis, as in loopinv/nestloop/userinv; a
  requires predicate over a subject the body rewrites is assumed
  preserved at loop heads (carried assumption, not re-examined
  here).
- Constant-write credit still covers store/atomic_store at offset
  +0 and plain constant assignment only; memset/memcpy
  destinations, non-zero offsets, arithmetic re-establish
  (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape traps at the body layer
  (memory_leak) before any contract check.
- Programmatic summaries for functions with no body in the stream
  (external callees) trap E2103, with or without invariant atoms;
  an external-summary trust surface needs its own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding rejected
  at the body layer, multi-function global merge conservatism
  carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
