#!/usr/bin/env bash
# Task 107 regression harness.
#
# Asserts two things against the LLVM backend of the given `sa` binary:
#   1. minim_task107.sa: 1,000,000 calls, each taking one of two release
#      paths, must emit exactly 1,000,000 free() calls (one per path).
#      Pre-fix this is 1 (only the early-return path frees).
#   2. minim_task107_no_double_free.sa: the Task 104 sa_mem_free -> alias
#      release shape must emit exactly 1,000,000 frees (no double free),
#      proving that keeping the sa_mem_free clear unlogged is unchanged.
#
# Usage: SA_BIN=/path/to/sa tests/task107_release_cross_path_regress.sh [sa-binary]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SA_BIN="${1:-${SA_BIN:-$ROOT/zig-out/bin/sa}}"
if [ ! -x "$SA_BIN" ]; then
    echo "task107-regress: sa binary not found: $SA_BIN" >&2
    exit 2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/count_free.c" <<'EOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <dlfcn.h>
static unsigned long long free_count = 0;
void free(void *ptr) {
    static void (*real_free)(void *);
    if (real_free == NULL) real_free = (void (*)(void *))dlsym(RTLD_NEXT, "free");
    free_count++;
    real_free(ptr);
}
__attribute__((destructor)) static void report_free_count(void) {
    fprintf(stderr, "[count_free] FREE_COUNT=%llu\n", free_count);
}
EOF
${CC:-cc} -shared -fPIC -O2 -o "$WORK/count_free.so" "$WORK/count_free.c" -ldl

count_frees() {
    local src="$1" name="$2" out
    # Fresh cwd + result directory: the .sa.bc cache is keyed by source and
    # does not invalidate when the backend changes, so never reuse one.
    local case_dir="$WORK/$name"
    mkdir -p "$case_dir"
    cp "$ROOT/$src" "$case_dir/repro.sa"
    (cd "$case_dir" && "$SA_BIN" build-exe repro.sa -o "$case_dir/repro" >/dev/null 2>&1)
    out=$(LD_PRELOAD="$WORK/count_free.so" "$case_dir/repro" 2>&1 >/dev/null) || {
        echo "task107-regress: $name aborted (possible double free): $out" >&2
        return 1
    }
    printf '%s\n' "$out" | sed -n 's/.*FREE_COUNT=\([0-9][0-9]*\).*/\1/p'
}

dual=$(count_frees minim_task107.sa dual_path)
nodbl=$(count_frees minim_task107_no_double_free.sa no_double_free)

echo "task107-regress: dual-path frees=$dual (expect 1000000)"
echo "task107-regress: alias-path frees=$nodbl (expect 1000000)"
[ "$dual" = "1000000" ] || { echo "task107-regress: FAIL dual-path" >&2; exit 1; }
[ "$nodbl" = "1000000" ] || { echo "task107-regress: FAIL alias-path" >&2; exit 1; }
echo "task107-regress: PASS"
