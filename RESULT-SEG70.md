# RESULT-SEG70 — asm-route stack round-trip elimination

Tree `/media/vdb/cb-seg70-work`, branch `cb-70-asm-slot`, base `5dfcaa76`.
Stage two step one of the JSON sonic-parity goal. No suites other than the
ones named below were run; no merge, no push, no other tree touched.

## 1. What the emitter was doing

`src/emit_x86/mod.zig:Func.reserve` gives every SLA variable its own frame
slot and never releases it. Each source assignment ends in
`movq %rax, -N(%rbp)` and the next statement begins with
`movq -N(%rbp), %rax`; the seg-57 peephole already had a store→load rule for
this shape, but it was off by default and its register rewrite emitted an
invalid `%%rax` operand (assembler: *bad register name `%%rax`*), so
`--asm-opt=basic` could not assemble the JSON drivers at all.

## 2. Design and layer choice

Two transformations, deliberately split by the information each needs.

### Emitter proper (`src/emit_x86/mod.zig`) — liveness-based slot reuse

Slot identity lives in `Func.var_offsets`, which only the emitter sees; a
GNU-as text filter cannot tell a dead scalar slot from a stack array or an
aliased address. `reuseSlots` (mod.zig:718 onward) therefore runs at the end
of `parseFuncs`:

* one tokenising pass over the function body builds each variable's live
  interval as the span between its first and last *appearance*. Using
  appearances instead of a precise def/use CFG is conservative for branches
  and back edges: any mention that could read the variable stays inside the
  span, so a recycled slot is never given to a variable whose predecessor
  might still be read.
* parameters are pinned to function entry (the prologue spills them before
  the first body line — without this, a later temporary can reuse and
  clobber a still-live parameter),
* variables whose address is taken (`&v`, `&mut v`) are pinned,
* reuse requires equal reservation sizes (stack arrays are never shared with
  scalars), and the frame size is recomputed from the lowest offset still
  in use.

Effect on `strings_1m`: 27 frames total 9,800 → 4,456 bytes (-54.5%), largest
frame 3,232 → 864 bytes.

### Peephole rules, invoked from the emitter's buffered function pass

The store→load forwarding and redundant-reload rules are block-local text
rewrites — the right *rule* layer is the seg-57 peephole, and their parsers
(`peephole.parseMovRegToMem`, `parseMovMemToReg`, `preservesRaxAndMem`) are
now exported and reused unchanged by `dropDeadStores` in the emitter.

The reason they are **invoked from a buffered per-function pass rather than
through the streaming writer filter** is measured, not stylistic: with the
default filter in the path, compile time on the 83 KB drivers rose about 7%,
over the 5% budget. Applying the same rules inside the emitter's existing
per-function buffer keeps the semantic layer (flag-neutral `mov` rewrites,
conservative `%rax` facts) while removing the per-line writer/vtable cost.

`dropDeadStores` also drops stores to frame offsets that are never read in
the function. It skips the first analysis pass entirely when no variable is
write-only, and never drops a store in a function that takes a frame address
with `leaq N(%rbp)` (an output buffer or stack array can read neighbouring
offsets that a literal-offset scan cannot see).

### Peephole (`src/emit_x86/peephole.zig`) — kept, fixed, opt-in

* fixed the `%%reg` rewrite bug (`%{s}` on an operand that already has `%`);
* zero-copy processing of complete lines in `consume`;
* exported the rule parsers for the emitter pass;
* remains as the full CB 57 set under `--asm-opt=basic`.

### Modes

`--asm-opt=off|roundtrip|basic` (`roundtrip` is the new default):

| mode | emitter passes (slot reuse / dead stores / load forwarding) | streaming peephole |
|---|---|---|
| `off` | no | no — byte-identical to pre-SEG70 |
| `roundtrip` (default) | yes | no |
| `basic` | yes | full seg-57 set |

## 3. Correctness gates

* Canaries on the asm route, both `system` and `zigcc` drivers, before and
  after: `hello=42`, `spawn42=42`, `barrier123` → `3`, all rc=0.
  `barrier123` source is `demos/rosetta/123_barrier_sync/main.sa`.
* Four JSON drivers, checksums unchanged in all 13 reps:
  `objarr_1m` 336700958, `objarr_10m` 31497251390,
  `deep_1m` 802889824, `strings_1m` 10639211.
* `--asm-opt=off` emitted `.s` is byte-identical to the baseline binary
  (md5 `6f4a5971ef6926069c071919c440a3c1` on `strings_1m`).
* `zig test src/emit_x86/mod.zig`: 32/32 pass.
* `zig build test` still shows the pre-existing environment failures
  (wasm/js matrices, net/pty/ssh/std-smoke and macro-surface suites). None
  is an asm-backend test.

Sources and scripts for the checks are in `tmp_seg70/` (untracked work dir):
`drv/*.sa` are the four seg-63 drivers with their corpus paths rewritten to
this tree; `selfcheck.py` is the interleaved harness; `results/selfcheck.json`
and `results/compile_final.json` hold the raw samples.

## 4. Numbers (interleaved same window, before and after adjacent)

Host is loaded by unrelated jobs (load average 8–10 on 8 cores), so wall time
jittered; compile time below uses child **CPU** time (user+sys), which is
stable. 13 reps for run time and instruction counts, 15 reps for compile
CPU time; median of each.

### Run time — four JSON drivers on the asm route

| corpus | before (ns) | after (ns) | speedup |
|---|---:|---:|---:|
| objarr_1m  | 275,693,264   | 223,285,995   | 1.235x |
| objarr_10m | 2,723,986,530 | 2,192,157,397 | 1.243x |
| deep_1m    | 436,089,167   | 343,666,054   | 1.269x |
| strings_1m | 93,864,040    | 71,393,896    | 1.315x |

### Compile time — `sa build-asm` on the same drivers

| corpus | before CPU (ms) | after CPU (ms) | delta |
|---|---:|---:|---:|
| objarr_1m  | 1038.9 | 1080.8 | +4.03% |
| objarr_10m | 1042.1 | 1084.1 | +4.03% |
| deep_1m    | 1037.1 | 1085.7 | +4.69% |
| strings_1m | 1023.3 | 1065.3 | +4.11% |

All four are inside the 5% ceiling. Unpinned wall medians from the same
window ranged from +2.60% to +6.54%; the high values track the concurrent
load, and a 21-rep confirmation of the worst case (`objarr_10m`) gave +3.42%
CPU and +0.13% on uncontended minima.

### Load + store instructions in the emitted `.s`

Counted from the emitted assembly text (literal `N(%rbp)` operands; load =
`movq/movb/movl/movw/movz* -N(%rbp), %reg`, store = `movq/... %reg, -N(%rbp)`):

| driver | before loads | after loads | before stores | after stores | before sum | after sum | delta |
|---|---:|---:|---:|---:|---:|---:|---:|
| strings_1m | 1604 | 1065 | 1329 | 1329 | 2933 | 2394 | -534 (-18.2%) |
| objarr_1m  | 1604 | 1065 | 1329 | 1329 | 2933 | 2394 | -534 (-18.2%) |

Total `movq` in both drivers: 3449 → 2927. Stores are unchanged because
none of these generated functions has a write-only frame slot; the store
elimination pass is present but has nothing to remove on this corpus.

## 5. Scope

Only `src/emit_x86/` and the CLI plumbing for `--asm-opt` were changed. The
SLA parser source and the LLVM route are untouched.
