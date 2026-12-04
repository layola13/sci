#!/bin/bash
# DEF-RELHOME-PANIC regression matrix (sci).
#
# A relative HOME must never panic any sa command that resolves the plugin
# home (fetch.zig defaultPluginsHome). Every cell passes iff it exits
# without a panic: rc=0, or a readable error (rc=1 with no panic text).
# rc=134 (unreachable/panic) or any "panic" text in stderr fails the cell.
#
# Usage:
#   tests/relhome_panic_matrix.sh [SA-BINARY] [WORK-ROOT]
# Defaults: SA-BINARY = <repo>/zig-out/bin/sa, WORK-ROOT = mktemp -d.
# The script seeds each test HOME with a copy of the installed `sla`
# plugin so check/build-exe/run exercise the real plugin-load path.
# The seed is the FORMAL install from the sandbox line (REPORT section 12,
# acceptance 1: sla 0.1.8, permissions.lock confirmed=true, dev_install=false,
# sandbox_enforced=true, measured in the enforcement cell 2026-12-04):
# /media/vdb/sa-build-exe-matrix/freshhome4/.local/share/sa_plugins/installed
# A plain file copy of that tree is what a formal install produces; the lock
# carries no absolute paths. If it is absent, fall back to the invoking
# user's own installed tree (a dev install there makes check/build-exe/run
# fall back to the readable "no frontend" error instead of rc=0, which the
# matrix still accepts as a pass). Cells whose HOME does not exist run
# unseeded.
# The install.zig home_path-override cell has no CLI surface and is covered
# by the plugin-host-smoke unit test "install home_path override normalizes
# relative paths" (real installFromPath with a relative override).
#
# Exit code: 0 iff every cell passes.
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SA="${1:-$REPO_ROOT/zig-out/bin/sa}"
P="${2:-$(mktemp -d /tmp/relhome-matrix.XXXXXX)}"
W="$P/work"
FIXTURE_SRC="$SCRIPT_DIR/relhome_panic_fixture"
SEED_SRC="${SA_RELHOME_SEED:-/media/vdb/sa-build-exe-matrix/freshhome4/.local/share/sa_plugins/installed}"
if [ ! -d "$SEED_SRC/sla" ]; then SEED_SRC="$HOME/.local/share/sa_plugins/installed"; fi
export PATH="/home/ctyun/.local/bin:$PATH"

if [ ! -x "$SA" ]; then echo "no sa binary: $SA" >&2; exit 2; fi
if ! command -v zig >/dev/null 2>&1; then echo "zig not on PATH (needed for plugin install cells)" >&2; exit 2; fi

mkdir -p "$W"
cp "$FIXTURE_SRC/hello_minim.sla" "$W/hello_minim.sla"
cd "$W" || exit 2
: > "$P/matrix.rc"
FAIL=0

# seed_home <home-dir>: fresh HOME dir with the installed sla plugin copied in.
seed_home() {
    rm -rf "$1"
    mkdir -p "$1/.local/share/sa_plugins"
    if [ -d "$SEED_SRC/sla" ]; then
        cp -r "$SEED_SRC" "$1/.local/share/sa_plugins/installed"
    fi
}

# prep_home <tag>: (re)create the HOME dir this cell's HOME value points at.
prep_home() {
    case "$1" in
        relnonexist) rm -rf "$W/does-not-exist" ;;
        abs) seed_home "$W/abshome" ;;
        *) seed_home "$W/relhome" ;;
    esac
}

# run <tag> <timeout> <env...>: ARGS holds argv. Records rc + panic scan.
run() {
    local tag="$1" to="$2"; shift 2
    env "$@" timeout "$to" "$SA" "${ARGS[@]}" > "$P/$tag.out" 2> "$P/$tag.err"
    local rc=$?
    echo "$rc $tag" >> "$P/matrix.rc"
    if [ $rc -eq 134 ] || grep -q "reached unreachable code" "$P/$tag.err" || grep -qi "panicked" "$P/$tag.err"; then
        echo "PANIC $tag rc=$rc" >> "$P/matrix.rc"
        FAIL=1
    fi
    echo "== $tag rc=$rc out1=$(head -c 100 "$P/$tag.out" | tr '\n' '|') err1=$(head -c 160 "$P/$tag.err" | tr '\n' '|')"
}

# --- plugin list: all HOME forms -----------------------------------------
for spec in "rel1 relhome" "rel2 ./relhome" "rel3 ../work/relhome" "relnonexist does-not-exist" "abs $W/abshome"; do
    set -- $spec; tag="$1"; home="$2"
    prep_home "$tag"
    ARGS=(plugin list); run "list-$tag" 60 HOME="$home"
done
ARGS=(plugin list); run "list-unset" 60 -u HOME
ARGS=(--version); run "version-relhome" 60 HOME=relhome

# --- check: all HOME forms (seeded sla) ----------------------------------
for spec in "rel1 relhome" "rel2 ./relhome" "rel3 ../work/relhome" "relnonexist does-not-exist" "abs $W/abshome"; do
    set -- $spec; tag="$1"; home="$2"
    prep_home "$tag"
    ARGS=(check hello_minim.sla); run "check-$tag" 60 HOME="$home"
done

# --- build-exe: all HOME forms (seeded sla) ------------------------------
for spec in "rel1 relhome" "rel2 ./relhome" "rel3 ../work/relhome" "relnonexist does-not-exist" "abs $W/abshome"; do
    set -- $spec; tag="$1"; home="$2"
    prep_home "$tag"
    rm -f "$W/out-$tag"
    ARGS=(build-exe hello_minim.sla -o "$W/out-$tag"); run "buildexe-$tag" 600 HOME="$home"
done

# --- run: all HOME forms (seeded sla) -------------------------------------
for spec in "rel1 relhome" "rel2 ./relhome" "rel3 ../work/relhome" "relnonexist does-not-exist" "abs $W/abshome"; do
    set -- $spec; tag="$1"; home="$2"
    prep_home "$tag"
    ARGS=(run hello_minim.sla); run "run-$tag" 300 HOME="$home"
done

# --- plugin install: all HOME forms (one shared fixture dir: install only
# reads it; `zig build` inside it is incremental after the first cell) -----
rm -rf "$W/fixture"; cp -r "$FIXTURE_SRC" "$W/fixture"
for spec in "rel1 relhome" "rel2 ./relhome" "rel3 ../work/relhome" "relnonexist does-not-exist" "abs $W/abshome"; do
    set -- $spec; tag="$1"; home="$2"
    prep_home "$tag"
    ARGS=(plugin install "$W/fixture"); run "install-$tag" 600 HOME="$home"
    ARGS=(plugin list); run "install-list-$tag" 60 HOME="$home"
    if ! grep -q "relhome-minim" "$P/install-list-$tag.out"; then
        echo "MISSING relhome-minim in install-list-$tag" >> "$P/matrix.rc"
        FAIL=1
    fi
done

echo "MATRIX DONE work=$P fail=$FAIL"
cat "$P/matrix.rc"
if [ "$FAIL" -ne 0 ]; then echo "MATRIX FAIL"; exit 1; fi
echo "MATRIX PASS"
exit 0
