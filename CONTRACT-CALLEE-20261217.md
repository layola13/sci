# CONTRACT-CALLEE-20261217

Callee summary check (muse 58484, baseline 5a14d649
contract-call-20261217).

## Shape

Attribute lines before a function that is called somewhere in the
stream are that callee's summary, associated with the function name
and its parameter names, instead of the contract-attr global merge.
Attribute lines before an uncalled function keep the entry-contract
global merge unchanged (@requires entry facts, @ensures discharge
obligations), so single-function attribute behavior is unchanged.

At a `call @f(args)` site with a summary for f:

- substituted callee @requires atoms must discharge from caller
  facts before the call; unproven traps E2100
  (PreconditionUnproven), a requires atom naming an unbound
  variable (not a parameter, not `ret`, not a constant) traps
  E2103, never skipped;
- subject arguments invalidate exactly as contract-call-20261217
  (borrow/move/bare, alias roots resolved first);
- substituted callee @ensures atoms are then issued as fresh
  facts, so an ensures re-establishing the caller predicate
  restores it; a weaker ensures does not restore a stronger fact
  (stale exact reference still E2108). Parameter names substitute
  to the positional argument root name; `ret` substitutes to the
  result-binding name. An ensures atom that cannot substitute
  (unknown variable, or `ret` without a result binding) is
  skipped, leaving the conservative invalidation in place.
  Ensures contradicting live facts trap E2100.

A callee without a summary, and call_indirect, keep the
unconditional subject-argument invalidation. Strict subset and
provisional codes (2100/2101/2102/2103/2108/2111) unchanged; no
attributes = zero change. The summary check runs on the contract
main path; with summaries present it runs even when caller facts
and requires are both empty, so an unsatisfied callee requires
still traps instead of passing silently.

Implementation: VerifyOptions gains contract_callees
(ContractCalleeSummary in reg_state_change.zig);
free_annotated_slice.zig attribute extraction binds pending
attribute lines to a following called function header, and
checkContractOnce discharges substituted requires, invalidates,
then issues substituted ensures around each summarized call.

## Probes

8 cases in contract_probe_root (contract_callee_probe.zig):
ensures re-establishing the subject predicate restores the fact;
weaker ensures E2108; satisfied requires plus ensures keeps the
fact; unsatisfied requires E2100; callee without summary E2108;
ensures restores through a borrow alias argument; ret ensures
binds the result name; ensures over another variable E2108.
Fail-before on 5a14d649: 5 FAIL (restore / satisfied / alias /
ret cases over-rejected, unsatisfied requires trapped E2108
instead of E2100), 3 regression cases OK. Pass-after 8/8, probe
root 526/526 (518 + 8).

## Registered, not in this segment

- The summary is trusted, not re-verified against the callee
  body (modular contract assumption, CB135). Verifying each
  callee body against its own summary inside the same stream is
  future work; until then a callee whose body violates its
  @ensures can restore a caller fact its body broke.
- Attribute lines before a called entry function bind as its
  summary rather than entry facts; a recursive entry contract
  therefore loses the global merge (loud over-rejection possible,
  never silent acceptance).
- Bare scalar subject argument over-invalidation (contract-call
  registered) unchanged; type-aware refinement still future.
- Alias table one table over the whole instruction stream,
  typed borrow binding rejected at the body layer, multi-function
  attribute global merge / full-body invalidation scan
  conservatism carried from contract-ret/contract-alias.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
