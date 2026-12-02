#!/usr/bin/env bash
# SA2 hardening batch 1: expand .sa2 in the original source directory (so
# relative @import paths resolve identically), run `sa check`, then clean up.
# No full-suite scan; only the 20 files of this batch are touched.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
EXP="$ROOT/experiments/sa2/out/sa2expand"
SA="$ROOT/zig-out/bin/sa"
OUTF="$HERE/check.out"
: > "$OUTF"

src_of() {
    case "$1" in
        ts_host)         echo sa_std/tree_sitter/ts_host.sa ;;
        ts_jsx)          echo sa_std/tree_sitter/ts_jsx.sa ;;
        ts_unicode)      echo sa_std/tree_sitter/ts_unicode.sa ;;
        barrier)         echo sa_std/sync/barrier.sa ;;
        ts_object)       echo sa_std/tree_sitter/ts_object.sa ;;
        sort)            echo sa_std/core/slice/sort.sa ;;
        ts_promise)      echo sa_std/tree_sitter/ts_promise.sa ;;
        mock_io)         echo sa_std/testing/mock_io.sa ;;
        mutex)           echo sa_std/sync/mutex/mutex.sa ;;
        ts_math)         echo sa_std/tree_sitter/ts_math.sa ;;
        condvar)         echo sa_std/sync/condvar.sa ;;
        mpsc_list)       echo sa_std/sync/mpsc_list.sa ;;
        ts_jsval)        echo sa_std/tree_sitter/ts_jsval.sa ;;
        raw)             echo sa_std/core/memory/raw.sa ;;
        growvec)         echo sa_std/alloc/growvec.sa ;;
        once)            echo sa_std/sync/once/once.sa ;;
        rwlock)          echo sa_std/sync/rwlock/rwlock.sa ;;
        ts_num)          echo sa_std/tree_sitter/ts_num.sa ;;
        ts_string)       echo sa_std/tree_sitter/ts_string.sa ;;
        ts_string_ts)    echo sa_std/string/ts/ts_string.sa ;;
        *) return 1 ;;
    esac
}

echo "name size orig_check expand structured expanded_check"
for sa2 in "$HERE"/*.sa2; do
    name="$(basename "$sa2" .sa2)"
    rel="$(src_of "$name")" || { echo "unknown $name"; continue; }
    src="$ROOT/$rel"
    size="$(stat -c%s "$src")"
    orig_check="$($SA check "$src" 2>&1 | head -1)"
    tmp="$ROOT/$(dirname "$rel")/${name}.harden1.sa"
    if ! "$EXP" "$sa2" "$tmp" >"$HERE/expand-$name.log" 2>&1; then
        echo "$name $size \"$orig_check\" EXPAND_FAIL - \"$(head -1 "$HERE/expand-$name.log")\"" | tee -a "$OUTF"
        rm -f "$tmp"; continue
    fi
    structured="$(grep -o '[0-9]\+ structured block' "$HERE/expand-$name.log" | grep -o '[0-9]\+')"
    exp_check="$($SA check "$tmp" 2>&1 | head -1)"
    echo "$name $size \"$orig_check\" - \"$structured\" \"$exp_check\"" | tee -a "$OUTF"
    rm -f "$tmp"
done
