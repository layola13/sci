#!/usr/bin/env python3
"""SEG105 rdtsc-based ct_eq / ct_select timing smoke check.

Compiles tools/seg105_ct_timing.c (which models the emitted ct_eq xor-accumulate
loop and both ct_select shapes), runs 1e6 samples per class after 10k warm-up,
and applies the amended acceptance rule |t| <= 4.5 (Welch t-test).

This environment is a container, not bare metal. Per the amended contract a
constant-time verdict is bare-metal only: the script prints the measured
numbers and the statistical bound result, but explicitly makes NO verdict.
If the cmov shape's |t| exceeds 4.5 it prints the mask-arithmetic fallback
instruction (CT_SELECT_MASK / `x = ctsel_mask cond, a, b`).
"""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "tools/seg105_ct_timing.c"
BOUND = 4.5


def main():
    zig = os.environ.get("ZIG", "zig")
    with tempfile.TemporaryDirectory(prefix="seg105-timing-") as td:
        exe = Path(td) / "ct_timing"
        cp = subprocess.run([zig, "cc", "-O2", "-o", str(exe), str(SRC), "-lm"],
                            text=True, capture_output=True)
        if cp.returncode != 0:
            print(f"[timing FAIL] compile: {cp.stderr.strip()[:500]}")
            sys.exit(1)
        rp = subprocess.run([str(exe)], text=True, capture_output=True)
        if rp.returncode != 0:
            print(f"[timing FAIL] run: {rp.stderr.strip()[:500]}")
            sys.exit(1)
        data = json.loads(rp.stdout)
    eq = data["ct_eq"]
    sel = data["ct_select"]
    print(f"samples/class={data['samples_per_class']} warmup={data['warmup']} bytes={data['bytes']}")
    print(f"ct_eq  equal mean={eq['equal']['mean']:.2f} cyc var={eq['equal']['var']:.2f}")
    print(f"ct_eq  diff  mean={eq['diff']['mean']:.2f} cyc var={eq['diff']['var']:.2f}")
    print(f"ct_eq  Welch t={eq['t']:.4f} (|t|<={BOUND}: {eq['pass']})")
    print(f"ct_select cmov fixed={sel['cmov']['fixed']:.2f} secret={sel['cmov']['secret']:.2f} t={sel['cmov']['t']:.4f} pass={sel['cmov']['pass']}")
    print(f"ct_select mask fixed={sel['mask']['fixed']:.2f} secret={sel['mask']['secret']:.2f} t={sel['mask']['t']:.4f} pass={sel['mask']['pass']}")
    if abs(sel["cmov"]["t"]) > BOUND:
        print("FALLBACK: cmov timing failed |t|>4.5; use CT_SELECT_MASK "
              "(x = ctsel_mask cond, a, b) instead of CT_SELECT.")
    else:
        print("FALLBACK: not needed (cmov within bound).")
    print("VERDICT: none claimed. Container is not bare metal; "
          "the amended contract requires bare-metal verdicts only.")
    # Only a hard execution failure is a gate failure; the statistical bound
    # result is reported, not used to claim constant-time on this host.
    return 0


if __name__ == "__main__":
    sys.exit(main())
