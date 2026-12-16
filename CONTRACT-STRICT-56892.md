# Contract strict subset boundary (56884/56892)

Base: a51bbedd (contract-checker-56348). Spec: CONTRACT-CORPUS-135
(CB135) seven conditions, mapped to the checker API surface that exists
today (VerifyOptions contract_width/contract_facts/contract_requires;
no contract attribute surface yet, that is contract-attr).

## Inside the strict subset (zero diagnostics expected)

- Single width: one registry width, i32 or i64 (CB135 condition 5).
  Mixed-width issuance -> PSA-E2102; out-of-width constant -> PSA-E2111.
- Conjunctive atomic difference comparisons only: lt/le/gt/ge/eq
  (CB135 condition 6). Facts and requires are conjunctions by list.
- Well-formed terms: var xor const; subject name non-empty.
- At least one subject per comparison.
- At most 63 distinct subjects per registry (difference-graph budget:
  64 nodes including ZERO).

## Outside: loud rejection, trap contract_unproven code 2103

Provisional PSA-E2103 contract-non-conjunctive. Never silent
acceptance, silent dropping, or exact-match-only discharge:

- ne fact or requires (baseline: silently dropped from graph /
  exact-match discharge).
- const-const comparison (no subject).
- malformed term carrying both var_name and non-zero const_value.
- empty subject name.
- subject overflow beyond 63 (baseline: graph edges silently dropped).

Enforced in contract_facts.checkStrictSubset (shape) +
Registry.issue (capacity); discharge/require reject outside shapes
before graph work. Checker main path maps error.OutsideSubset to
trap_code 2103.

## Contradictory facts: 2100, not 2101

Facts that are jointly unsatisfiable are precondition-unsatisfiable:
PSA-E2100 contract-precondition-unproven (CB135). Baseline main path
reported 2101; corrected in this segment. Unproven requires remains
2101.

## Provisional code register (PSA-E21xx, awaiting ruling)

Implemented on checker main path:
- 2100 contract-precondition-unproven (contradictory facts/requires)
- 2101 contract-postcondition-unproven (requires not discharged)
- 2102 contract-width-mismatch
- 2103 contract-non-conjunctive (this segment: outside strict subset)
- 2108 contract-fact-invalidated
- 2111 contract-constant-bound

Reserved in CB135, not implemented (no surface yet):
- 2104 contract-recursive, 2105 contract-cross-module,
  2106 contract-async, 2107 contract-indirect-call,
  2109 contract-exit-width, 2110 contract-interval-conflict,
  2112 contract-dominance.

Stable code remains provisional SA-VER-003. All codes provisional
until muse ruling; this segment registers, does not finalize.

## Not in this segment

Contract attribute surface (contract-attr), subject-generation
invalidation on the main path (no assignment hook), CB135 conditions
1-4 and 7 surfaces (module/async/direct/recursion/exit) — no API
surface exists to enforce them on yet.
