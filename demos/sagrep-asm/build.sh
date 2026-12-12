#!/bin/sh
set -eu
cd "$(dirname "$0")"
frontend=${SA_SLA:-/media/vdb/kit-work/item0/toolchain/sa}
backend=${SA_NATIVE:-/media/vdb/cb-seg94-land/zig-out/bin/sa}
if [ "$#" -ne 1 ]; then
    printf 'usage: sh build.sh llvm|asm\n' >&2
    exit 2
fi
scratch=$(mktemp -d /tmp/sagrep-build.XXXXXXXX)
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
cp sagrep.sla platform.sai platform.c asm-prepare.py "$scratch/"
root=$PWD
cd "$scratch"
export SA_PLUGIN_DEV=1
export SLA_NO_FRESHNESS_CACHE=1
export ZIG_LOCAL_CACHE_DIR="$scratch/.zig-cache"
"$frontend" sla build sagrep.sla --no-cache --out sagrep.sa
python3 -c '
from pathlib import Path
p = Path("sagrep.sa")
s = p.read_text()
old = "@sla__sagrep_run("
assert s.count(old) == 1, "unexpected SLA export shape"
for name in ("sagrep_run", "scan_file", "scan_span"):
    marker = f"@sla__{name}("
    assert s.count(marker) >= 1, f"missing SLA function {name}"
    s = s.replace(f"\n{marker}", f"\n@export sla__{name}(", 1)
p.write_text(s)
'
case "$1" in
    llvm)
        "$backend" build-obj sagrep.sa --dce full --no-incremental --release-fast -o sagrep.o
        "${CC:-cc}" -pthread -O2 -Wall -Wextra platform.c sagrep.o -o sagrep
        mv sagrep "$root/sagrep"
        ;;
    asm)
        python3 asm-prepare.py
        "$backend" build-asm sagrep.sa --lib --asm-opt=off -o sagrep.s
        "${CC:-cc}" -pthread -DSAGREP_ASM -O2 -Wall -Wextra -no-pie -Wl,-z,noexecstack platform.c sagrep.s -o sagrep-asm
        mv sagrep-asm "$root/sagrep-asm"
        ;;
    *) exit 2 ;;
esac
