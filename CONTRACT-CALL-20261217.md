# CONTRACT-CALL-20261217

Call-argument write-through invalidation (muse 58455, baseline
a5b49248 contract-alias-20261217).

## Shape

Passing a contract subject, or its borrow alias, as a call argument
lets the callee mutate through the parameter. The caller entry fact
therefore invalidates at the call, exactly like a direct write
(57213 subject generation, contract-assign, contract-alias):
stale exact reference traps E2108, broken chain E2101, strict
subset and provisional codes unchanged, no attributes zero change.

Argument forms that name a register whose storage may be written
through, in `call @f(args)` and `call_indirect fp(args)` alike
(result-binding `r = call ...` included):

- borrow `&name` (optional offset, e.g. `&x+0`);
- move `^name`;
- bare `name` (pointer copy; a scalar copy over-invalidates,
  registered conservative below).

Names resolve through the borrow-alias table first (`y = &x`,
`call @bump(&y)` / `call @bump(y)` invalidate x). Any other
argument segment is scanned for embedded `&name` borrows.
Constants and value expressions naming no borrow do not
invalidate; arguments naming another register keep the fact live.

Implementation: `free_annotated_slice.zig` checkContractOnce scan
gains a CallArgIter over the parenthesised argument list
(top-level comma split) and invalidates each resolved subject
argument; subject-name test factored into isSubjectName.

## Probes

8 cases in contract_probe_root (contract_call_probe.zig):
borrow of subject, borrow of alias, alias bare, subject bare,
subject among later arguments, result-binding call — all E2108;
borrow of other name and call without subject argument stay live.
Fail-before on a5b49248: the 6 write-through cases silently
accepted (verify OK), the 2 live cases OK. Pass-after 8/8,
probe root 518/518 (510 + 8).

## Registered, not in this segment

- Bare scalar subject argument over-invalidates: the scan cannot
  distinguish a scalar value copy from a pointer copy, so both
  invalidate (conservative, never under-invalidates). A future
  type-aware refinement may keep scalar copies live.
- Callee summary refinement (@requires/@ensures of the callee
  proving no write) is not consulted; every subject argument
  invalidates regardless of callee body.
- Alias table is one table over the whole instruction stream
  (conservative across functions, carried from contract-alias);
  typed borrow binding still rejected at the body layer.
- Multi-function attribute global merge / full-body invalidation
  scan conservatism carried from contract-ret.
- Provisional codes PSA-E21xx / SA-VER-003 await ruling.
