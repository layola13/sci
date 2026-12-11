# Core SA2 differential acceptance (Linux x86-64)

This tests the existing SA2 implementation on the `sa2` branch. The product front door is `sa check x.sa2` / `sa build x.sa2`. The unmodified native ASM command accepts plain SA: expand to `.sa`, verify with `sa check`, emit with `sa build-asm`, then `as --64` + `ld`. Emission by itself is **not** validation, linkage or a runtime pass.

Use the same release-mode LLVM-enabled SA CLI and sa_std archive for both arms. Build the expander from `src/sa2/expand.zig`, not an old copy from experiments. Build the baseline expander from a separate worktree at the recorded upstream commit. Use fresh **project-local** working directories and caches on a suitable disk; never clear another run's caches. The scripts require fresh output directories, do not install plugins or modify source, and never select SAB.

Example invocations after building those binaries (`$OUT` is a persistent scratch directory outside the working tree):

    PYTHONDONTWRITEBYTECODE=1 python3 tests/sa2_core/accept.py --sa "$SA" --expander "$AFTER" --work "$OUT/semantics"
    PYTHONDONTWRITEBYTECODE=1 python3 tests/sa2_core/corpus.py --sa "$SA" --before "$BEFORE" --after "$AFTER" --work "$OUT/corpus"
    PYTHONDONTWRITEBYTECODE=1 python3 tests/sa2_core/benchmark.py --sa "$SA" --before "$BEFORE" --after "$AFTER" --work "$OUT/timing"

* `accept.py`: independent fixed exit/stdout/stderr oracle for handwritten and expanded code; exercises the real CLI on SA2, both linked native ELF routes, and four named rejection fixtures. The binary-heap oracle extracts the entire real `sa_binary_heap_peek` from sa_std, not a reimplementation or stub; one call is empty and one holds 37. Compiler corpus cases reference the original `p2_if.sa` and `p5_print.sa` in place. `scope_invalid.sa2` is checked, never executed. Any wrong result fails, even if handwritten and expanded paths fail identically.
* `corpus.py`: compare full diagnostic strings by relative filename across **tracked** archived SA2 files, then independently check each changed text on the same verifier. Only whole release-line changes are admissible. Library rewrites retain relative imports using an isolated copy of sa_std.
* `benchmark.py`: exclusive machine window, one warmup pair plus eight alternating pairs by default; elapsed time from source text to linked ELF, including expansion and verification in **both** arms. Fresh paths/app caches, warmed OS/toolchain caches; no assertion about machine-cold builds. The larger real hashmap rewrite is timed before/after for **expansion only**. No numbers from these tiny executable fixtures extrapolate to production Redis/nginx.

All three scripts preserve a machine-readable `receipt.json` under their own work directory. A red gate must stay red until its independent oracle passes. See the versioned RESULT for observed passes, inherited failures and performance scope.
