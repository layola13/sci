# PTR_MEMSET_BLOCK missing-[END_MACRO] harness

4 probes for muse 45880: `sa_std/core/ptr/ptr.sa` defined
`[MACRO] PTR_MEMSET_BLOCK` without `[END_MACRO]`, swallowing the
`PTR_MEMMOVE_BLOCK` definition that follows it. See CLAIMS.md for
the claim surface and pre-fix readings.

- `probes/p_*.sa`: memset fill, memset partial (no overrun),
  memmove, memcpy control. Each imports `sa_std/ptr.sa`.
- `run_probes.sh`: per probe, an LLVM leg (`sa build`, flattener
  macro registry) and an asm leg (macro blocks extracted verbatim
  from ptr.sa prepended to the probe body, `sa build-asm
  --asm-driver=system`), plus a [MACRO]/[END_MACRO] balance scan
  of ptr.sa. Run from the repo root; requires a `sa` built in this
  tree at `zig-out/bin/sa` (SA env var overrides).
- `passafter/`: per-probe run dirs (generated, not committed).

Expected on the fixed tree: TOTAL pass=4 fail=0, MACRO_BALANCE ok.
On the unfixed base: pass=1 fail=3 (only the memcpy control).
