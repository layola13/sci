# CONTRACT-REVERIFY-20261217

Callee body re-verification of the ensures summary (muse 58544,
baseline ea1dea8e contract-callee-20261217).

## Shape

Before the main contract scan, every callee summary is re-verified
once against its function body in the same instruction stream:
the summary @requires atoms become entry facts and the bound
@ensures atoms (variables are parameters or `ret`) become discharge
obligations, checked with the existing registry scan in body mode.
A body that cannot prove its own @ensures traps loudly
(contract_unproven, existing provisional codes: unproven ensures
E2101, stale exact fact E2108, contradictory facts E2100) instead
of restoring a caller fact at the call site. A summary whose
function has no body in the stream traps E2103; it is never
silently trusted. Ensures atoms naming an unbound variable are
skipped here exactly as at the call site, where they are never
issued either.

In body mode an ensures subject is a contract subject. It is
re-established only by:

- a constant store/assignment through it (`store p+0, <const>`,
  offset absent or +0, or `name = <const>`) in a straight-line
  body (no br/br_null/jmp/early_return/try, at most one return),
  issuing subject == const; a constant falsifying an evaluable
  ensures atom taints the subject, so a later good write in scan
  order (possibly another branch arm) cannot re-establish it;
- a summarized nested call whose substituted ensures mention it,
  in a straight-line body; nested summaries are the ones already
  re-verified here, once each.

Any other mutation of an ensures subject (non-constant write,
non-zero-offset store, control-flow body, call without
re-establishing ensures, call_indirect) taints it for the rest of
the scan and the obligation cannot discharge. Move/release
consumption of a parameter is not a value mutation in body mode
(the pointee value the ensures speaks about is unchanged); the
main scan keeps the assign-segment invalidation unchanged.
Requires facts preserved by an unmutating body prove the ensures
as before; `ret` ensures bind per return point as contract-ret.

Recursion: the recursive call consults the summary being checked
(induction over the body); each summary is re-verified exactly
once at the top level, so re-verification itself never recurses.
Termination is not checked here.

Strict subset and provisional codes (2100/2101/2102/2103/2108/
2111) unchanged; no attributes and no summaries = zero change;
honest callees keep the callee-segment restore behavior.

Implementation: free_annotated_slice.zig checkContract gains a
main/body mode; main mode re-verifies summaries first
(reverifyCalleeSummaries locates each body slice), body mode adds
taint tracking, straight-line detection and constant-write credit
in checkContractOnce. Main-mode scan semantics unchanged.

## Probes

10 cases in contract_probe_root (contract_reverify_probe.zig):
body store violating ensures E2101; honest constant store restores;
non-constant store E2101; ensures without requires or write E2101;
requires preserved restores; partial conjunct violated E2101;
branch-only re-establish E2101; nested summarized callee
re-establishes; recursive honest ret ensures passes; recursive
body violating ret ensures E2101. Fail-before on ea1dea8e: 6 FAIL
(silent-trust false accepts), 4 honest cases OK. Pass-after 10/10,
probe root 536/536 (526 + 10).

## Registered, not in this segment

- Straight-line restriction is conservative: an honest branchy or
  multi-return callee that re-establishes its ensures on every
  path over-rejects loudly (CFG-aware body check is future work).
  Straight-line re-establish after a falsifying/non-constant write
  also over-rejects (taint never clears).
- Constant-write credit covers store/atomic_store at offset +0
  and plain constant assignment to the ensures subject only;
  memset/memcpy destinations, non-zero offsets, arithmetic
  re-establish (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape (`call @inner(p)` inside outer)
  traps at the body layer (memory_leak) before any contract
  check; nested credit is probed via ret ensures instead.
- Programmatic summaries for functions with no body in the stream
  (external callees) now trap E2103 instead of being trusted;
  an external-summary trust surface needs its own ruling.
- Duplicate summaries for one name re-verify against the first
  body in the stream; the call site also uses the first summary.
- Bare scalar subject argument over-invalidation, alias table
  one table over the whole stream, typed borrow binding rejected
  at the body layer, multi-function global merge conservatism
  carried from earlier segments.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
