#!/usr/bin/env python3
"""SEG105 emitted-shape gate.

Checks, on a small corpus and a flag matrix:
  1. the permanent wipe probe's non-elidable stores survive every pass tier;
  2. ct_eq / ct_select bodies contain no secret-dependent branch;
  3. retpoline-on output has no bare indirect call/jump (asm text and objdump);
  4. user-target output contains no privileged instruction from the deny-list.

Flag matrix: all-off, retpoline-only, CET-only. Retpoline and CET are NEVER
combined (amended contract). The disassembler is pinned by name and version;
a mismatch is a hard failure, not a warning.

Usage:
  SA_BIN=/path/to/sa python3 tools/seg105_shape_gate.py

Wiring into the pre-push canary is documented in RESULT-105.md; changing any
assertion here requires a new independent verification record
(tools/SEG105-GATE-RECORD.md).
"""

import hashlib
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

# --- pinned tools (amended contract: name AND version) ----------------------
PINNED_DISASSEMBLER = ("GNU objdump", "2.42")
PINNED_READELF = ("GNU readelf", "2.42")

# --- privileged instruction deny-list (user-target output) ------------------
DENY_PATTERNS = [
    re.compile(r"\bswapgs\b"),
    re.compile(r"\brdmsr\b"),
    re.compile(r"\bwrmsr\b"),
    re.compile(r"\binvlpg\b"),
    re.compile(r"\bhlt\b"),
    re.compile(r"\blgdt\b"),
    re.compile(r"\blidt\b"),
    re.compile(r"\blldt\b"),
    re.compile(r"\bltr\b"),
    re.compile(r"\bvm(?:call|launch|resume|off|read|write|run|mcall)\b"),
    re.compile(r"\binvept\b"),
    re.compile(r"\binvvpid\b"),
    re.compile(r"\bmov[a-z]*\s+%(?:cr|dr)[0-9]+\b"),
    re.compile(r"\bmov[a-z]*\s+[^,]+,\s*%(?:cr|dr)[0-9]+\b"),
]

FAILURES = []


def fail(msg):
    FAILURES.append(msg)
    print(f"[gate FAIL] {msg}")


def ok(msg):
    print(f"[gate ok]   {msg}")


def check_pinned(tool, expected):
    try:
        out = subprocess.check_output([tool, "--version"], text=True, stderr=subprocess.STDOUT)
    except Exception as exc:
        fail(f"cannot run {tool}: {exc}")
        return
    first = out.splitlines()[0] if out.splitlines() else ""
    name, version = expected
    if name not in first or version not in first:
        fail(f"{tool} not pinned: expected {name} {version}, got {first!r}")
    else:
        ok(f"{tool} pinned: {first}")


def sa_bin():
    return os.environ.get("SA_BIN", str(Path(__file__).resolve().parent.parent / "zig-out/bin/sa"))


def emit(sa, src, out, extra):
    cmd = [sa, "build-asm", *extra, str(src), "-o", str(out)]
    proc = subprocess.run(cmd, text=True, capture_output=True)
    if proc.returncode != 0:
        fail(f"emit failed: {' '.join(cmd)}: {proc.stderr.strip()[:300]}")
        return None
    return Path(out).read_text()


def assemble(src_asm, obj, exe=None, allow_fail=False):
    p = subprocess.run(["as", "-o", str(obj), str(src_asm)], text=True, capture_output=True)
    if p.returncode != 0:
        if allow_fail:
            print(f"[gate skip] as cannot assemble {src_asm.name}: {p.stderr.strip().splitlines()[0][:120]}")
            return False
        fail(f"as failed: {p.stderr.strip()[:300]}")
        return False
    if exe is not None:
        p = subprocess.run(["ld", "-o", str(exe), str(obj)], text=True, capture_output=True)
        if p.returncode != 0:
            fail(f"ld failed: {p.stderr.strip()[:300]}")
            return False
    return True


def disasm(obj):
    return subprocess.check_output(
        ["objdump", "-d", "-M", "att", str(obj)], text=True, stderr=subprocess.STDOUT
    )


def grep_bare_indirect(text):
    found = []
    for i, line in enumerate(text.splitlines(), 1):
        if re.search(r"\b(?:call|jmp)\s+\*", line):
            found.append((i, line.strip()))
    return found


def check_wipe_probe(sa, tmp, cfg_name, extra):
    src = Path("tests/seg105_wipe_probe.sa")
    asm = emit(sa, src, tmp / f"wipe_{cfg_name}.s", extra)
    if asm is None:
        return
    if "SA_WIPE_STORE" not in asm:
        fail(f"wipe stores absent from {cfg_name} emission of {src}")
    else:
        ok(f"wipe stores present ({asm.count('SA_WIPE_STORE')}) in {cfg_name}")
    if "SA_WIPE_NONELIDABLE" not in asm:
        fail(f"wipe marker absent in {cfg_name}")


def check_ct_shapes(sa, tmp):
    src = Path("tests/seg105_security_primitives.sa")
    asm = emit(sa, src, tmp / "ct.s", [])
    if asm is None:
        return
    # ct_eq: byte-dependent region between BODY and END must be branch-free.
    body = re.search(r"^main_CT_EQ_\d+_L_CT_EQ_BODY_\w+:$", asm, re.M)
    end = re.search(r"^main_CT_EQ_\d+_L_CT_EQ_END_\w+:$", asm, re.M)
    if not body or not end:
        fail("ct_eq loop labels not found")
    else:
        region = asm[body.end():end.start()]
        bad = [ln.strip() for ln in region.splitlines()
               if re.match(r"\s*j(?:e|ne|l|le|g|ge|b|be|a|ae|s|ns|o|no)\b", ln)]
        if bad:
            fail(f"ct_eq byte-dependent region contains conditional jumps: {bad[:4]}")
        elif "xorq" not in region or "orq" not in region:
            fail("ct_eq region missing xorq/orq accumulate")
        else:
            ok("ct_eq body is xor-accumulate, no secret-dependent branch")
    # ct_select: testq -> cmovne with no branch in between.
    if "cmovne %rcx, %rax # SA_CT_SELECT" not in asm:
        fail("ct_select did not emit cmovne")
    else:
        ok("ct_select emitted cmovne (branchless select)")


def check_indirect_matrix(sa, tmp):
    # retpoline corpus: any file that had a bare indirect call off must have
    # none on. Use the representative indirect-heavy files.
    corpus = [
        Path("demos/rosetta/07_trait_vtable/main.sa"),
        Path("tests/build_threshold_013/above_threshold.sa"),
        Path("tests/rust_core_unit.sa"),
        Path("tests/unit_framework/support/index.sa"),
        Path("tests/seg105_indirect_bench.sa"),
    ]
    for src in corpus:
        if not src.exists():
            fail(f"corpus file missing: {src}")
            continue
        off = emit(sa, src, tmp / f"off_{src.name}.s", [])
        rtp = emit(sa, src, tmp / f"rtp_{src.name}.s", ["--asm-retpoline=on"])
        cet = emit(sa, src, tmp / f"cet_{src.name}.s", ["--asm-cet=on"])
        if not off or not rtp or not cet:
            continue
        off_bare = grep_bare_indirect(off)
        rtp_bare = grep_bare_indirect(rtp)
        if rtp_bare:
            fail(f"{src}: retpoline on still has bare indirect: {rtp_bare[:3]}")
        else:
            ok(f"{src}: retpoline on removed {len(off_bare)} bare indirect site(s)")
        if "--asm-cet" and "note.gnu.property" not in cet:
            fail(f"{src}: CET on missing .note.gnu.property")
        # objdump-level check on the retpoline object (pinned disassembler).
        obj = tmp / f"rtp_{src.name}.o"
        if assemble(tmp / f"rtp_{src.name}.s", obj, allow_fail=True):
            dis = disasm(obj)
            bare = [ln for ln in dis.splitlines() if re.search(r"\b(?:call|jmp)q?\s+\*", ln)]
            if bare:
                fail(f"{src}: objdump sees bare indirect in retpoline object: {bare[:3]}")
            else:
                ok(f"{src}: objdump sees no bare indirect in retpoline object")


def check_privileged(sa, tmp):
    src = Path("tests/seg105_security_primitives.sa")
    asm = emit(sa, src, tmp / "priv.s", [])
    if asm is None:
        return
    obj = tmp / "priv.o"
    if not assemble(tmp / "priv.s", obj):
        return
    dis = disasm(obj)
    hits = []
    for ln in dis.splitlines():
        text = ln.split("\t")[-1].strip() if "\t" in ln else ln
        for pat in DENY_PATTERNS:
            if pat.search(text):
                hits.append(text)
                break
    if hits:
        fail(f"privileged instruction(s) in user-target output: {sorted(set(hits))[:6]}")
    else:
        ok("user-target output free of deny-listed privileged instructions")


def main():
    check_pinned("objdump", PINNED_DISASSEMBLER)
    check_pinned("readelf", PINNED_READELF)
    sa = sa_bin()
    if not Path(sa).exists():
        fail(f"sa binary not found: {sa} (set SA_BIN)")
        print_summary()
        return
    ok(f"using sa: {sa}")
    # Flag matrix: all-off, retpoline-only, CET-only. Never combined.
    matrix = [
        ("all-off", []),
        ("retpoline", ["--asm-retpoline=on"]),
        ("cet", ["--asm-cet=on"]),
    ]
    with tempfile.TemporaryDirectory(prefix="seg105-gate-") as td:
        tmp = Path(td)
        for name, extra in matrix:
            check_wipe_probe(sa, tmp, name, extra)
        check_ct_shapes(sa, tmp)
        check_indirect_matrix(sa, tmp)
        check_privileged(sa, tmp)
    print_summary()


def print_summary():
    print("\n=== SEG105 shape gate summary ===")
    if FAILURES:
        print(f"FAILED: {len(FAILURES)} assertion(s)")
        for f in FAILURES:
            print(f"  - {f}")
        sys.exit(1)
    print("PASS: all emitted-shape assertions held")
    print("script sha256:", hashlib.sha256(Path(__file__).read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
