# RESULT-SEG65 — word-at-a-time JSON string scanning in pure SLA

Tree `/media/vdb/cb-seg65-work`, branch `cb-65-json-swar`, base
`6f1e9493` (`cb-63-json-sa`). No benches beyond the self-check below were
run; the main session verifies independently.

Verdict: **stage one is reached on the LLVM route** — `strings_1m` went
from ~170 MB/s to ~355 MB/s, above the 337.4 MB/s sonic v1.15.5 number
measured on 2026-12-05. No corpus lost on either route: the asm route is
neutral-to-faster everywhere, and the LLVM route is faster everywhere.

## 1. What changed

All timed-path code is still pure SA source in
`sa_std/encoding/json_dom_sa.sla`; no new extern, no `libsa_std.a` helper,
no Zig code in the parse path.

### New SWAR primitives (SLA hygienic macros, inline in the emitted `.sa`)

| macro | role |
|---|---|
| `swar_zero(out, x)` | `0x80` in each byte lane of `x` that is zero (borrow trick) |
| `swar_string_mask(out, w)` | marks closing quote (`0x22`), backslash (`0x5c`) and ASCII control bytes (`< 0x20`) in one u64 |
| `swar_nonws_mask(out, w)` | marks the byte lanes that are **not** JSON whitespace |
| `swar_first(out, mask)` | lane (0..7) of the lowest marked byte, O(1) via `mask ^ (mask-1)` and a multiply |

They are macros, not functions, because the installed SLA frontend ignores
`inline fn`: a function call per eight bytes erased most of the gain on
both backends. Hygiene renames macro locals; no call survives in the
emitted SA.

### Functions changed

- `scan_string` — loads 8 bytes per `PTR_READ_U64`, skips clean words with
  `dl += 8`, and on a marked word advances to the marked lane and runs the
  original single-byte handler. Quote, escape and surrogate-pair logic is
  the seg-63 code inlined into that one handler, so error behaviour and
  decoded lengths are unchanged. Control bytes are flagged by the SWAR
  mask but remain ordinary literal bytes in the handler, as before.
- `skip_ws` — byte check first; the SWAR word loop engages only after a
  whitespace byte is actually seen. Structural whitespace is absent from
  all four corpora, so the common case costs one byte load and four
  compares, exactly as before.
- `put_node`, `put_link`, `node_kind`, `node_payload`, `node_link`,
  `node_key_len`, `node_parent`, `parse_value` — the `node_ptr`/`word_ptr`
  helper calls were inlined as pointer arithmetic. This is the supporting
  change that removes a small asm-backend regression: those helpers sat on
  every DOM read/write and their call cost exceeded the add on the
  unoptimising emitter.
- `pack2`, `hi32`, `lo32` — functions became inline macros for the same
  reason; all call sites hoist a temp and invoke the macro.

The generated `sa_std/encoding/json_dom_sa.sa` and the four inlined
`experiments/asm_exp/json_bench/sa_dom/bench_dom_*.sa` drivers were
regenerated from the changed source.

## 2. Self-check

Cold SLA cache, `SLA_NO_FRESHNESS_CACHE=1`, `sa` and plugin from the
seg-63 tree (identical toolchain source to this tree). Drivers built with
`sa build-asm --asm-driver=system` and `sa build-exe --no-incremental`.
Control binaries were built from the unmodified `HEAD` source in the same
work dir and same window; 7 interleaved runs per cell, medians, MB/s.

| corpus | route | control | this branch | ratio | checksum |
|---|---|---|---|---|---|
| objarr_1m | asm | 32.7 | 36.0 | 1.10x | 336700958 |
| objarr_1m | llvm | 76.6 | 109.4 | 1.43x | 336700958 |
| objarr_10m | asm | 33.8 | 36.9 | 1.09x | 31497251390 |
| objarr_10m | llvm | 81.0 | 105.1 | 1.30x | 31497251390 |
| deep_1m | asm | 18.7 | 23.3 | 1.24x | 802889824 |
| deep_1m | llvm | 47.0 | 57.4 | 1.22x | 802889824 |
| strings_1m | asm | 112.6 | 112.6 | 1.00x | 10639211 |
| strings_1m | llvm | 169.5 | 354.6 | 2.09x | 10639211 |

Checksums match the four required values on every corpus and route.
Build smoke: SLA translation of `json_dom_sa.sla` succeeds and all eight
drivers link; the standalone `sa build` of the parser itself still ends
with `undefined symbol: main`, which is expected (no `@main` in the
parser source).

## 3. SLA primitive gaps found

No extern was added to work around any of these; all are handled in pure
SLA above.

1. **No bit-scan / CTZ primitive.** There is no `ctz`, `bsf` or equivalent
   on the SLA surface. `swar_first` uses the `mask ^ (mask-1)` + multiply
   trick instead. A native low-byte-index intrinsic would be simpler and
   slightly cheaper.
2. **`inline fn` is a no-op in the installed frontend.** It parses, but the
   emitted `.sa` still contains a `call`. Only hygienic `macro` bodies are
   expanded inline; hot helpers must be written as macros.
3. **Macro bodies cannot see file `const`s.** Referencing a module-level
   constant from a macro body fails with `UndefinedVariable`; all bit
   patterns are therefore repeated as literals inside the macros.
4. **Const-initialiser literals are restricted.** `const X: u64 = 1u64;`
   is a codegen error, `const X: u64 = 18446744073709551615;` is a syntax
   error, and 16-digit hex literals above `i64::MAX` fail lexing with
   `InvalidCharacter`. Large u64 patterns have to be written inline as
   suffixed decimal literals inside functions/macros.
5. **Tuple returns are still mis-lowered on the asm backend** (seg-63
   gap). Pair returns remain packed as `(hi << 32) | lo` in one u64.
6. `sa sla <verb>` is advertised by the CLI help but is not dispatched by
   the installed toolchain; translation uses `SA_PLUGIN_DEV=1 sa build
   <file>.sla`, which emits the sibling `.sa` before the link step.
