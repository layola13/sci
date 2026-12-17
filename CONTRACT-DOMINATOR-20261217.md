# CONTRACT-DOMINATOR-20261217

Dominator interval determination for enclosing-loop invariant
atoms (muse 58957, baseline f5b222a3
contract-otherloop-20261217). Enclosing was syntactic interval
containment alone: a loop entered by a jump from outside its
enclosing interval still got the enclosing assumption on its
head segments and owed the enclosing atoms on its back-edge
segments, with no dominator analysis -- an assumption without a
dominator basis, and an obligation burden on a loop the
enclosing loop never entered.

## Shape

Enclosing determination is now a conjunction: one head's
interval [head label instruction, last back-edge instruction
targeting it] strictly contains another head's interval AND the
enclosing head dominates the enclosed head in the body CFG
(every path from the slice entry, instruction 0, to the
enclosed head passes through the enclosing head). Only then do
the enclosing head's bound atoms join the enclosed head's
segments on both sides, exactly as in otherloop: assumed as
entry facts on segments starting at the enclosed head, owed as
obligations on segments ending at a back edge to the enclosed
head, assumption paired with obligation.

Without a dominator basis the atoms are neither assumed nor
owed:

- a bypass jump from before the enclosing head straight into
  the enclosed head, or into the enclosed body past its head,
  or a sibling loop jumping into the enclosed loop: the
  enclosed segments neither assume nor owe the enclosing
  atoms. An exit proof needing the enclosing atom now traps
  loudly instead of passing on an ungrounded assumption; an
  enclosed body that destroys the enclosing subject no longer
  traps on an obligation the enclosing loop never imposed.
- an unreachable enclosed head is dominated by nothing but
  itself, so it gets no enclosing pair (in practice the body
  layer rejects the dead-code shapes first,
  fallthrough_forbidden).
- an unresolvable jump/branch target anywhere in the body
  slice removes every enclosing pair conservatively: an
  unknown edge could enter any head from outside, so dominance
  is not established. (The body layer rejects the dead-code
  shapes that would carry one before the contract check.)

Interval containment is still required: overlapping intervals
where the outer head dominates the inner head but does not
contain its interval (inner back edge after the outer back
edge) get no assumption, exactly the perloop behavior -- a
registered precision limit, not silently widened. True
nesting, transitive nesting, sibling loops, plain
@invariant(P), @invariant(LABEL, P) without nesting, the call
site, exit/zero-iteration full-ensures obligations, and the
linear fallback (more than four back edges,
try/early_return/panic, unresolvable targets, over
path/instruction caps; still owes every invariant atom) are
unchanged. No per-loop invariant, main mode, strict subset,
and provisional codes (2100/2101/2102/2103/2108/2111)
unchanged; no attributes and no summaries = zero change.
Dominators are computed only when per-loop invariants exist.

Implementation: free_annotated_slice.zig cfgSuccessors /
bodyDominators (Cooper-Harvey-Kennedy iterative immediate
dominators over the body CFG, entry instruction 0,
unreachable idom -1) / dominatesHead, and
appendLoopAtomsWithEnclosing requiring interval containment
and dominance; checkContract computes dominators once per
body-mode segment set.

## Probes

9 cases in contract_probe_root (contract_dominator_probe.zig):
bypass jump into inner owes no outer atom passes; bypass jump
into inner exit needing outer atom traps E2101; jump into
inner body past head exit needing outer atom traps E2101;
sibling jump into inner owes no outer atom passes; true
nested exit needing outer invariant passes; true nested outer
destroyed inside inner traps E2101; sibling top-level loops
assume nothing traps E2101; jump to outer head keeps the
enclosing assumption passes; overlapping intervals with the
outer head dominating the inner head still get no assumption
traps E2101. Fail-before on f5b222a3: the two owes-no-atom
cases over-rejected and the two assumption cases passed
silently (4 FAIL, 608/612, baseline 603 intact).
Pass-after 9/9, probe root 612/612 (603 + 9).

## Registered, not in this segment

- Interval containment is still required alongside dominance:
  overlapping intervals where the outer head dominates the
  inner head but does not contain its interval get no
  enclosing pair. Dominance alone as the determination is a
  precision widening for a later ruling.
- An enclosing invariant established only after the enclosed
  loop, or destroyed inside it and rebuilt after it, still
  traps: the enclosing invariant must hold at enclosed head
  arrivals.
- More than four back edges, try/early_return/panic bodies,
  over path/instruction caps, and unresolvable branch targets
  keep the conservative linear scan.
- Head-pass entry facts include @requires alongside the
  ensures and invariant hypothesis, as in loopinv/nestloop/
  userinv/perloop/otherloop; a requires predicate over a
  subject the body rewrites is assumed preserved at loop heads
  (carried assumption, not re-examined here).
- Constant-write credit still covers store/atomic_store at
  offset +0 and plain constant assignment only; memset/memcpy
  destinations, non-zero offsets, arithmetic re-establish
  (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape traps at the body layer
  (memory_leak) before any contract check.
- Programmatic summaries for functions with no body in the
  stream (external callees) trap E2103, with or without
  invariant atoms; an external-summary trust surface needs its
  own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first
  summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding
  rejected at the body layer, multi-function global merge
  conservatism carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
