# CONTRACT-ALIAS-20261217

Alias/borrow write-through invalidation (muse 58395, baseline
88ea9092). Residual registered since contract-assign: writing
through a borrow alias of a contract subject escaped the subject
invalidation scan, so a stale entry fact could silently discharge.

## Surface

- Borrow binding `y = &x` (instruction kind .borrow, plain left
  name) registers alias y -> x in scan order.
- A write-through instruction naming an alias resolves through the
  alias table (borrow chains z = &y resolve transitively, cycle
  capped) to the aliased root name; if the root is a contract
  subject, its facts invalidate (generation bump) exactly like a
  direct write. Write-through kinds: store, atomic_store, memcpy,
  memset, memmove, transfer destination.
- Read-only alias use (load), alias move/release consumption
  (^y / !y) and writes through an alias of another name do not
  invalidate.
- Stale-fact exact reference stays E2108, broken chain E2101;
  strict subset and provisional codes unchanged; no attributes =
  zero behavior change (scan runs only with contract options).

## Registered, not in this segment

- Alias table is one table over the whole instruction stream
  (conservative across functions; same-name alias in another
  function can over-invalidate, never under-invalidate).
- Typed borrow binding `y: ptr = &x` is rejected at the body
  layer (unknown_register); not parsed as an alias.
- transfer through a borrow alias is rejected at the body layer
  (transfer_into_borrow); scan resolution covers it anyway.
- Call-argument write-through (callee mutates through a passed
  pointer/borrow) is cross-function, outside this segment.
- Multi-function attribute global merge / full-body invalidation
  scan conservatism carried from contract-ret.
