#!/usr/bin/env python3
"""SA2 hardening batch 2: expand each .sa2 in the source directory, compare
against the original through the same expander, and run sa check. No full suite.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
HERE = os.path.dirname(os.path.abspath(__file__))
EXP = os.path.join(ROOT, "experiments/sa2/out/sa2expand")
SA = os.path.join(ROOT, "zig-out/bin/sa")

SOURCES = {
    "mpsc": "sa_std/sync/mpsc.sa",
    "linked_list": "sa_std/collections/linked_list.sa",
    "hashset": "sa_std/collections/hashset/hashset.sa",
    "vec": "sa_std/alloc/vec.sa",
    "btree_set": "sa_std/collections/btree/btree_set.sa",
    "hashmap": "sa_std/collections/hashmap/hashmap.sa",
    "btree_map": "sa_std/collections/btree/btree_map.sa",
    "binary_heap": "sa_std/collections/heap/binary_heap.sa",
    "vec_deque": "sa_std/collections/deque/vec_deque.sa",
}

LABEL = re.compile(r"^(L[A-Za-z0-9_%]+):\s*$")
BR = re.compile(r"^\s*br\s+\S+\s*->\s*\S+\s*,\s*\S+\s*$")
JMP = re.compile(r"^\s*jmp\s+\S+\s*$")
OPMAP = {"add": "+", "sub": "-", "mul": "*", "sdiv": "/", "srem": "%",
         "eq": "==", "ne": "!=", "slt": "<", "sle": "<=", "sgt": ">", "sge": ">="}
TMPRE = re.compile(r"^(__sa2_e_\d+) = (" + "|".join(OPMAP) + r") (.*)$")


def read(p):
    with open(p, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def write(p, lines):
    with open(p, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def expand(src, dst):
    return subprocess.run([EXP, src, dst], capture_output=True).returncode == 0


def effective(lines):
    """Instruction lines with labels/br/jmp removed and generated expression
    temporaries collapsed back to their source form."""
    raw = []
    for l in lines:
        s = l.strip()
        if not s or s.startswith("//") or s.startswith("/*") or s.startswith("*") or LABEL.match(s):
            continue
        if BR.match(s) or JMP.match(s):
            continue
        raw.append(s)
    out, i = [], 0
    while i < len(raw):
        m = TMPRE.match(raw[i])
        if m and i + 1 < len(raw):
            mv = re.match(r"^(\w+) = (__sa2_e_\d+)$", raw[i + 1])
            if mv and mv.group(2) == m.group(1):
                out.append(f"{mv.group(1)} = {m.group(2)} {m.group(3)}")
                i += 2
                continue
        out.append(raw[i])
        i += 1
    return out


def check(path):
    r = subprocess.run([SA, "check", path], capture_output=True, text=True)
    line = (r.stdout or r.stderr).splitlines()[0]
    return line


def main():
    print("name orig_lines sa2_lines save pct orig_check expanded_check effective_equal")
    for name, rel in SOURCES.items():
        src = os.path.join(ROOT, rel)
        sa2 = os.path.join(HERE, name + ".sa2")
        orig = read(src)
        new = read(sa2)
        # expand original through the same expander to get the comparison baseline
        base_tmp = os.path.join(ROOT, os.path.dirname(rel), "_harden2_baseline.sa")
        out_tmp = os.path.join(ROOT, os.path.dirname(rel), name + ".harden2.sa")
        if not expand(src, base_tmp):
            os.remove(base_tmp) if os.path.exists(base_tmp) else None
            print(f"{name} SKIP baseline expand failed")
            continue
        baseline = effective(read(base_tmp))
        os.remove(base_tmp)
        if not expand(sa2, out_tmp):
            print(f"{name} EXPAND_FAIL")
            continue
        expanded = effective(read(out_tmp))
        eq = baseline == expanded
        oc = check(src).split(":")[0]
        ec = check(out_tmp)
        save = len(orig) - len(new)
        pct = 100.0 * save / len(orig)
        print(f"{name} {len(orig)} {len(new)} {save} {pct:.2f} {oc} {ec} {eq}")
        os.remove(out_tmp)

    # runtime probe: same @main appended to original and to .sa2 before expansion
    src = os.path.join(ROOT, SOURCES["hashmap"])
    sa2 = os.path.join(HERE, "hashmap.sa2")
    probe = [
        "", "@main() -> i32:", "L_HARDEN2_PROBE:",
        "    cap = call @map_next_capacity(17)", "    return cap", ""
    ]
    o_probe = os.path.join(ROOT, "sa_std/collections/hashmap/_harden2_orig_probe.sa")
    e_probe2 = os.path.join(HERE, "_harden2_probe.sa2")
    e_probe = os.path.join(ROOT, "sa_std/collections/hashmap/_harden2_exp_probe.sa")
    write(o_probe, read(src) + probe)
    write(e_probe2, read(sa2) + probe)
    if expand(e_probe2, e_probe):
        results = {}
        for tag, p in (("orig", o_probe), ("expanded", e_probe)):
            r = subprocess.run([SA, "run", p], capture_output=True)
            results[tag] = (r.returncode, r.stdout)
        print("runtime_probe exit_code_stdout_equal",
              results["orig"] == results["expanded"], results)
    else:
        print("runtime_probe EXPAND_FAIL")
    for p in (o_probe, e_probe2, e_probe):
        if os.path.exists(p):
            os.remove(p)


if __name__ == "__main__":
    main()
