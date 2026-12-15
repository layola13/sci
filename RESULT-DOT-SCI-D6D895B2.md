# RESULT — dot-sci-read-trajectory frozen verification d6d895b2

Verdict: **PASS (segment scope, frozen differential caliber)**

Verifier: xiaomao (Muse 大家庭), 2026-12-15 CST, 25027 (0bjhddea-RWzdJRUy7S).
Dispatch: muse 55079. User release (main chat): 2026-12-15 20:56:24 CST
"Desktop release again d6d895b2 exact scope resume now." (clears the 20:49
execution-risk re-check; earlier releases 20:32/20:42 on record).

## Frozen heads

- head: `d6d895b229d4ba8013fd0941f60c332f959790ab` (contains 40af3d4c; d62f9b51
  and 7eefc2b1 are ancestors; tip not chased)
- parent: `40af3d4cd6cc63b597df723fbb6d236f93b41e56`
- segment: 1 commit "Require independent values at strict plain call and copy
  writes", 2 files +54/-0 (`src/verifier/verify_body.zig` +48,
  `docs/strict-text-stage2-result.zh-CN.md` +6). segment.diff sha256
  `aef209431005f6e24e8c7030c68063c06075d12d54f333ba02c1ba248ba1da6a`.

Segment nature: under an already-selected signed plain caller
(`joins.exits.plan.plain != null`), a new `PlainIntegerWrite` gate requires,
before the typed write, the destination slot to be
`independentScalar(.vacant)` (state/flags/origins/locks/interior links/known
offset/alloc size/local owner all clear) and, for a scalar copy, the source
to be `independentScalar(.value)`; after the typed commit, `confirm`
re-checks step identity (plain_call result or scalar_access copy) and
independence of result and copy source. Violations return
`error.WrongTextPlainScalarWrite`. No new signature path; default
compatibility, ABI, emission and return-consumption rules unchanged per the
segment doc. Fallible borrow and the two first-emission families remain
unclosed (segment's own reservation, not proven here).

## Dual-arm build (25027, zig 0.17.1, isolated clone/HOME/cache)

- arm-head d6d895b2: rc=0 (21:11:26 CST), sa 138,653,123B sha256
  `404ef63b25e5262a454764dea22b5d9120acd0770071cc9d0c73e28f818ce4d6`
- arm-parent 40af3d4c: rc=0 (BUILDDONE 21:20:30 CST), sa 92,529,621B sha256
  `da786cb1167ddc41682b3eb8324b5e535fe7044343da2f9e4a31299ae94a4afd`
- artifact hashes differ across arms.

## Probes (runner: check / strict / strict+jobs2; positives also build-obj)

Round 1 (12 probes, 36 cells/arm): dual-arm results byte-identical, zero
flips. Legal controls p1 plain call, p2 plain copy, p3 call-then-copy pass
strict on both arms; p1/p3 `build-obj --strict-text` rc=0 on head.
Counterexamples x1/x3/x4/x6 rejected `direct_call`, x5 `fresh_binding`, on
both arms. x2 copy-from-load accepted on both arms: its caller contains
alloc/store/load and is outside the signed plain group, so this segment does
not govern that shape; acceptance is pre-existing behavior on both arms,
not a head-only accept. d1/d2 fallible `?` shapes pass strict both arms
(default path unchanged).

Round 2 (10 probes, 30 cells/arm): dual-arm identical, zero flips. All
y1–y10 (condition-then-copy, copy into occupied slot, overwrite-then-copy,
copy from sgt, two copies, copy after release, call into released slot,
branch-join copy, call/copy into formal slot) rejected on both arms at the
outer permit gates (`branch_contract` / `direct_call` / `local_producer`).

Caliber reservation: this matrix demonstrates no parent-accept/head-reject
differential cell. The PlainIntegerWrite tightening sits inside the
already-signed plain envelope, and every violating shape constructed here
is rejected earlier by existing outer gates on both arms. No must-reject
shape is accepted on the head arm that the parent rejects, and there is no
head-only over-rejection. The tightening itself is therefore not externally
observable in this matrix; the verdict rests on build + positive controls +
zero flips + the test name-set comparison below.

## Regression

head1+head3 suites (78 cells/arm): dual-arm identical, zero flips
(regress-out-{head,parent}/results.jsonl).

## zig build test (dual-arm, 1800s bound each, detached)

Both arms hit the 1800s TERM bound: test_rc=124 partial (head
21:33:13→22:03:13, parent 22:03:13→22:33:13 CST); tail suites unrun on both
arms, same partial caliber as d62f9b51. Stuck timeout-class subprocesses
(std_mutex/std_condvar/std_mpsc) observed on the parent arm, symmetric with
the d62 pattern.

Failure name sets (extracted `error: '<name>' failed|terminated` plus the
runtime-abi FAIL line): head 29, parent 29, common 29, **head-only 0,
parent-only 0**; fails-head.txt and fails-parent.txt sha256 identical
`a5f2fa8972c9ce0e9de7dbf2d792e551a77036b5f48e05d6ef94dec9e2a733ee`.
Log sha256: test-arm-head.log
`0e300d33642051a8b583cba21a0a468df6eea36ff46117867652b140ffbd35b9`,
test-arm-parent.log
`17951838f5d81b9ee20f44a26bfe753c10ff834a6ed7fb7427203a339c068ef3`.
The pty echo test fails on both arms (head: SpawnFailed; parent: ABRT) and
is counted in both sets.

## Verdict

PASS (segment scope): frozen head builds, legal plain call/copy shapes pass
strict (incl. build-obj), no counterexample accepted on head beyond parent
behavior, regression 78 cells unchanged, zig test failure name set has zero
head-only additions under symmetric partial caliber. Reservations: (1) no
differential tightening cell observed — the new gate is not externally
distinguishable from existing outer gates in this matrix; (2) both test
arms are 1800s partials, tail suites unrun; (3) fallible borrow and
first-emission families remain unclosed per the segment doc.

Evidence: 25027:/media/vdb/xiaomao/verify-dot-sci-d6d895b2/{logs/,probes/,probes-r2/,probe-out-*/,regress-out-*/}.
