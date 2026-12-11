# SA2 density: replay from pinned sources

Base is `e0b50865d338f9746bf89fe7f1fc403741eddf03`. The branch still emits ordinary SA.
Build `src/sa2/expand.zig` at the base and candidate as two native executables
(`zig build-exe src/sa2/expand.zig -O ReleaseFast -femit-bin=...`), plus a ReleaseFast
`sa` CLI with the repository's supported LLVM/Zig environment at each revision.
Supply absolute paths below; keep all test, import, frontend, SDK and toolchain
caches in a project-owned work directory, never in a shared production cache.
No selector in a backend is changed.

    python3 tests/sa2_density/metrics.py
    python3 tests/sa2_density/archive.py --expander "$BEFORE" --work "$WORK/a0"
    python3 tests/sa2_density/archive.py --expander "$AFTER" --work "$WORK/a1"
    python3 tests/sa2_density/score.py --after "$AFTER" --work "$WORK/score"
    python3 tests/sa2_density/local_surface.py
    python3 tests/sa2_density/pairs.py --before "$BEFORE" --after "$AFTER" --sa "$SA_AFTER" --work "$WORK/pairs"
    python3 tests/sa2_density/integrated.py --sa "$SA_AFTER" --work "$WORK/integration"
    python3 tests/sa2_core/accept.py --expander "$AFTER" --sa "$SA_AFTER" --work "$WORK/core"
    taskset -c "$CPU" python3 tests/sa2_density/timing.py --before "$BEFORE" --after "$AFTER" --sa-before "$SA_BEFORE" --sa-after "$SA_AFTER" --work "$WORK/timing" --pairs 32

Run the last command without other builds or benchmarks. The two source-to-ELF rows
time fresh per-arm input files, warmed tool/OS caches, upfront SA verification, the
unmodified ASM emitter, as and ld; execution oracles and hash comparison are outside
the timed interval. The third row is *expansion only*, not a program build.

`freeze.py` and `archive.py --write-baseline` are base-only maintenance tools.
Do not regenerate expected material on the candidate to make it pass.
`core` is expected to exit 1 on these trees: independent handwritten and SA2-derived
ASM outputs remain wrong for move, scope and stdlib-heap. The specific failures remain
in the checked-in receipt and cannot be removed to obtain a green run.
