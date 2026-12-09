#!/usr/bin/env python3
"""Generate one self-contained .sa bench driver per corpus.

The SLA compiler emits the parser (json_dom_sa.sla -> json_dom_sa.sa);
this script inlines that .sa into a driver so BOTH sci backends see the
parser in a single translation unit (build-asm does not flatten @import).
The timed region calls only @sla__json_dom_checksum.
Corpus paths are cwd-relative (corpus/<name>.json); the built binaries
run with cwd = the json_bench directory. Nothing machine-specific is
baked into the generated drivers.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
PARSER = os.path.join(ROOT, "sa_std", "encoding", "json_dom_sa.sa")
NAMES = ["objarr_1m", "objarr_10m", "deep_1m", "strings_1m"]


def main():
    parser = open(PARSER, encoding="utf-8").read()
    template = open(os.path.join(HERE, "bench_dom_template.sa"), encoding="utf-8").read()
    template = template.replace('@import "sa_std/encoding/json_dom_sa.sa"\n', "")
    for name in NAMES:
        path = "corpus/" + name + ".json"
        driver = template.replace("__PATH__", path).replace("__PLEN__", str(len(path.encode("utf-8")))).replace("__ITERS__", "10")
        out = parser + "\n// ---- bench driver ----\n" + driver
        with open(os.path.join(HERE, "bench_dom_" + name + ".sa"), "w", encoding="utf-8") as f:
            f.write(out)
        print(name, len(out))


if __name__ == "__main__":
    main()
