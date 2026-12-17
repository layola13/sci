# CONTRACT-NEGOFFSET-20261217

contract negative offset conservative pricing implementation
segment (muse 59340, user exact-scope release 2026-12-17
14:04 CST, baseline 883b8aa1 contract-memset-20261217).

## Pricing finding

The SA surface syntax has no negative-offset address form.
`parseAddress` (flattener line_classifier_parse, common/atomic)
splits the address on '+' only, and the layout offset parses as
u64, so `store p-16, -1 as i64` is InvalidSyntax at the
flattener and `atomic_store p-16, ...` is forbidden_syntax
1001 when the atomic layer re-parses the raw text in the body
verifier. No frontend can emit a negative offset today. This
segment therefore prices the verifier raw_text form only and
adds no syntax; a surface form, if ever wanted, needs its own
ruling and would then inherit the interval arithmetic proven
here. Probes exercise the form by flattening a legal
placeholder store and rewriting that one instruction's
raw_text before verification.

## Form

Disjoint-offset preservation (contract-constcredit-20261217)
covered a store/atomic_store at a positive offset at or past
the subject width. The negative side is now priced
conservatively:

- A store at a negative offset preserves the subject (neither
  establishes nor destroys: no credit, no invalidation/taint,
  local-constant and pointee table entries survive) only when
  the store width is provable from an explicit `as <type>`
  suffix with a known fixed byte width (i8/u8/bool 1,
  i16/u16/f16 2, i32/u32/f32 4, i64/u64/f64/usize/isize/ptr 8,
  i128/u128 16) and the whole written interval ends strictly
  before offset +0: `offset + store_width < 0`. The stored
  value need not be constant; only the interval is priced.
- Edge-touching (`offset + store_width == 0`), overlapping,
  missing `as` suffix (width unknown) and unknown type names
  keep the conservative mutation treatment exactly as before.
- atomic_store shares the disjoint predicate, but its
  negative raw form is rejected by the atomic layer
  (forbidden_syntax 1001) before contract pricing applies;
  registered, not expanded.
- memcpy/memmove/memset destinations at a disjoint negative
  offset are not in this face and still taint, mirroring the
  positive side.

Implementation: `storeTypeWidth` plus the negative arm of
`disjointOffsetStore` in free_annotated_slice.zig. Positive
offset, establishment, call points, loop invariants, strict
subset and provisional codes unchanged; no attributes and no
summary means zero change.

## Probes

11 cases in contract_probe_root (contract_negoffset_probe.zig):
disjoint negative store as i64, interval ending one byte
before zero, narrow as i32 pricing, pointee proof surviving a
disjoint negative store; edge-touching, overlapping, missing
suffix and wide as i128 reaching zero still E2108; memcpy
negative destination still E2108; atomic_store negative form
forbidden_syntax 1001; surface syntax has no negative address
form (flattener InvalidSyntax). Fail-before on baseline
883b8aa1: 4 positive over-rejects plus the pointee case, 5
FAIL, 666/671, baseline 660 all pass. Pass-after 11/11, probe
root 671/671.

## Residuals

- No negative-offset surface syntax; verifier-level pricing
  only. atomic_store negative form forbidden_syntax 1001.
- Edge-touching intervals stay conservative by pricing, even
  though byte-disjoint; widening needs a ruling.
- memcpy/memset disjoint-offset destinations still taint
  (both signs).
- Borrow-alias source does not establish; subject-relative
  rebuild over-rejects; pointee/local constants bound before a
  loop head are invisible inside segment scans.
- Domination-only determination precision widening, external
  callee summary trust E2103 and provisional codes await
  rulings. Over four back edges / try / early_return / panic /
  over-cap keep the linear conservative scan.
