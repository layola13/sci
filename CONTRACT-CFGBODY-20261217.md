# CONTRACT-CFGBODY-20261217

CFG-aware callee body re-verification (muse 58584, baseline
526689e3 contract-reverify-20261217).

## Shape

In body mode (callee summary re-verification), the checker now
enumerates acyclic CFG paths from body entry to each return (or
fallthrough off the end of the body) and runs the existing
registry scan once per path: @requires atoms are entry facts, bound
@ensures atoms are discharge obligations, and `ret` binds at that
path's return operand. Every path must discharge; a path that does
not re-establish the ensures traps loudly (unproven ensures E2101,
stale exact fact E2108, contradictory facts E2100, unbindable ret
E2103), exactly the existing provisional codes.

Per path, the reverify credit rules apply with path knowledge:

- a constant store/assignment through an ensures subject
  (`store p+0, <const>`, offset absent or +0, or `name = <const>`)
  re-establishes subject == const, including after an earlier
  tainting write on the same path (the last write on the path
  decides the value; taint clears);
- a summarized nested call whose substituted ensures mention the
  subject re-establishes it, likewise after taint on the path;
- any other mutation (non-constant write, non-zero-offset store,
  call without re-establishing ensures, call_indirect) taints the
  subject for the rest of the path;
- requires facts preserved along a path prove the ensures as
  before; move/release consumption is not a value mutation in body
  mode, unchanged.

Conservative fallback: a body with a back edge (loop),
try/early_return/panic, an unresolvable branch/jump target, more
than 64 acyclic paths, or more than 4096 instructions uses the
reverify segment's linear scan unchanged (taint never clears, no
credit in a control-flow body, ret checked per return point over
the whole stream). The fallback over-rejects loudly; it never
silently accepts. Straight-line bodies enumerate as one path and
keep reverify behavior, except taint-then-re-establish now passes
(path semantics). Main-mode scan semantics unchanged; strict
subset and provisional codes (2100/2101/2102/2103/2108/2111)
unchanged; no attributes and no summaries = zero change.

Implementation: free_annotated_slice.zig checkContract enumerates
CFG paths in body mode (enumerateCfgPaths/CfgWalk, label/br/
br_null/jmp target parsing from raw text) and calls
checkContractOnce per path with path_scan=true; path_scan makes
the scan straight-line by construction and lets const/nested
credit clear taint (untaintSubject). Each summary is still
re-verified once; recursion consults the summary as before.

## Probes

11 cases in contract_probe_root (contract_cfgbody_probe.zig):
branch both arms re-establish passes; re-establish after join
passes; multi-return every path re-establishes passes;
multi-return one path not re-established E2101; taint then
re-establish on same branch path passes; straight-line taint then
re-establish passes; one arm falsifying ensures E2101; one arm
breaking preserved requires E2108 (stale exact fact, same code
before and after); requires preserved across branch passes; loop
body re-establish stays conservative E2101; nested summarized call
both arms ret ensures passes. Fail-before on 526689e3: 7 FAIL
(6 loud over-rejects, 1 code expectation), 4 regression OK.
Pass-after 11/11, probe root 547/547 (536 + 11).

## Registered, not in this segment

- Loop bodies (any back edge) keep the conservative linear scan:
  an honest loop callee that re-establishes its ensures
  over-rejects loudly; loop-invariant body checking is future
  work. Same for try/early_return/panic bodies, bodies over the
  path/instruction caps, and unresolvable branch targets.
- Path enumeration is exponential in branch count before the cap;
  the 64-path cap bounds it, over-cap bodies over-reject.
- Constant-write credit still covers store/atomic_store at offset
  +0 and plain constant assignment only; memset/memcpy
  destinations, non-zero offsets, arithmetic re-establish
  (add/sub) and ret-via-local-constant over-reject.
- Nested ptr delegation shape (`call @inner(p)` inside outer)
  traps at the body layer (memory_leak) before any contract
  check; nested credit is probed via ret ensures instead.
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
