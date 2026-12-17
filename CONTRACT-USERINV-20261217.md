# CONTRACT-USERINV-20261217

User-written loop invariant surface (muse 58790, baseline d0bfaa8e
contract-nestloop-20261217).

## Syntax ruling status

The dispatch did not fix a spelling and CB135
(/media/vdb/ctyun/cb-132/work/CONTRACT-CORPUS-135.md) defines no
invariant form; it defines the same-family attribute macros
@requires/@ensures before a function declaration (section 1.1).
The minimal surface implemented here is the same-family attribute
line @invariant(P) before a called function, alongside
@requires/@ensures. P is a conjunction (&&) of atomic difference
comparisons over subject names / integer constants, the strict
subset unchanged. This spelling is registered for muse ruling; if
a different surface is ruled, only the parser prefix changes.

## Shape

The bound @invariant atoms join the @ensures atoms (ret atoms
excluded) as the induction invariant at every back-edge
instruction during callee body re-verification:

- establishment segments (entry to each back edge reached) must
  discharge ensures-without-ret plus invariant;
- preservation segments (head to each back edge reached) take
  requires+ensures-without-ret+invariant as entry facts (the
  invariant hypothesis) and must discharge the same obligations;
- exit paths (head to a return) take the same entry facts and
  must discharge the full ensures, ret bound at that return;
- zero-iteration acyclic paths keep cfgbody semantics (requires
  entry facts, full ensures obligations); the invariant is a
  back-edge proposition and is not owed on a path that never
  reaches a back edge, but establishment is still checked on the
  entry segment to the back edge even if a zero-iteration exit
  exists.

A loop needing an invariant stronger than its ensures (a local
rebuilt each iteration that the exit return depends on) now
verifies; the same body without @invariant over-rejects E2101 as
before. The call site is unchanged: the invariant is an internal
proposition, never issued to the caller, and callee requires
discharge / ensures issuance are untouched. Invariant subjects
get the same constant-write credit and taint treatment as ensures
subjects in body mode, including on exit and zero-iteration
segments whose obligations stay the ensures alone. The linear
fallback (more than four back edges, try/early_return/panic,
unresolvable targets, over path/instruction caps) adds the
invariant atoms to the obligations, so it over-rejects an honest
user-invariant loop exactly like an ensures-invariant one, never
silently accepts.

Malformed invariant lines trap loudly, never silently ignored:
disjunction, single & or |, ne, malformed atoms and trailing junk
E2103 (strict subset, same parser as @requires/@ensures); ret
inside @invariant E2100 (as in @requires, CB135 SB-04); an
invariant name bound to no parameter and no body assignment or
mutation E2103 (unlike an unbound ensures atom, which is skipped
at both re-verification and the call site, an unbound invariant
name is a user proposition that resolves to nothing); @invariant
before a function that is never called, or with no following
function, E2103 (the surface is callee body re-verification only,
never an entry assumption merged into main facts; a programmatic
contract_invariant in main mode traps the same). The flattener
passes @invariant lines through raw before classification, like
@requires/@ensures (body-retpanic lesson: a comparison-bearing
attribute line must not allocate registers).

No @invariant = ensures-as-invariant behavior unchanged; main
mode, strict subset, and provisional codes (2100/2101/2102/2103/
2108/2111) unchanged; no attributes and no summaries = zero
change.

Implementation: ContractCalleeSummary.invariant and
VerifyOptions.contract_invariant (reg_state_change.zig);
emitparsedline.zig attribute passthrough; free_annotated_slice.zig
attribute extraction binding pending @invariant lines to the
called function header, reverifyCalleeSummaries bound-name check,
checkContract invariant obligations/facts per segment kind and
linear-fallback obligation merge, isEnsuresSubject /
constFalsifiesEnsures covering invariant subjects.

## Probes

12 cases in contract_probe_root (contract_userinv_probe.zig):
stronger-invariant honest loop passes; same body without
@invariant over-rejects E2101; invariant not established E2101;
preservation breaks E2101; exit cannot prove ensures E2101;
disjunctive invariant E2103; ret in invariant E2100; unbound
invariant name E2103; entry-function invariant E2103; nested-loop
stronger invariant passes; invariant conjunction with an ensures
subject passes; not-established with a zero-iteration exit still
traps E2108 (stale exact fact). Fail-before on d0bfaa8e: the
@invariant line was not an attribute line, was classified as an
assignment allocating a register, and the body layer panicked
(index out of bounds, ABRT) on the first probe. Pass-after 12/12,
probe root 581/581 (569 + 12).

## Registered, not in this segment

- The @invariant spelling itself awaits muse ruling (above).
- More than four back edges, try/early_return/panic bodies, over
  path/instruction caps, and unresolvable branch targets keep the
  conservative linear scan; an honest user-invariant callee there
  over-rejects loudly.
- The invariant is one conjunction for every back edge of the
  body; per-loop distinct invariants (inner stronger than outer)
  are not expressible and over-reject if needed.
- Head-pass entry facts include @requires alongside the ensures
  and invariant hypothesis, as in loopinv/nestloop; a requires
  predicate over a subject the body rewrites is assumed preserved
  at loop heads (carried assumption, not re-examined here).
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
