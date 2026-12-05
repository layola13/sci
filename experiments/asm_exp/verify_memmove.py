#!/usr/bin/env python3
"""Task 53 — memmove overlap differential harness.

Runs the same SA corpus (programs/p_memmove_overlap.sa) through two codegen
paths and compares each of the six 64-byte output lines byte for byte against
a Python temp-buffer oracle (the definition of C memmove):

  LLVM : sa build-exe -o ...   (llvm.memmove intrinsic)
  ASM  : standalone emitter -> as --64 -> ld -static (direction-aware rep movsb)

The corpus re-prepares buf[i]=i before each case, so the oracle input is
bytes(range(64)) for every case.

Usage:
  python3 experiments/asm_exp/verify_memmove.py [--sa BIN] [--emit BIN]
"""
import argparse
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXP = ROOT / "experiments" / "asm_exp"
SRC = EXP / "programs" / "p_memmove_overlap.sa"
WORK = pathlib.Path("/home/ctyun/cb-perf-home")

# (label, dst, src, n) — must mirror the corpus exactly.
CASES = [
    ("dst<src overlap", 8, 12, 16),
    ("dst>src overlap", 12, 8, 16),
    ("identical",       8, 8, 16),
    ("non-overlap",     32, 8, 16),
    ("n=0",             8, 32, 0),
    ("n=1",             16, 8, 1),
]


def oracle(dst, src, n):
    buf = bytearray(range(64))
    tmp = bytes(buf[src:src + n])       # read all n bytes into a temp buffer
    buf[dst:dst + n] = tmp               # then write them out
    return bytes(buf)


def run(argv):
    return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def check(path, out):
    # Each case emits exactly 64 data bytes followed by one 0x0a newline.
    # Do NOT split on b"\n": byte value 10 is itself valid corpus data.
    stride = 65
    if len(out) != stride * len(CASES):
        print(f"  {path}: WRONG byte count {len(out)} (want {stride * len(CASES)})")
        print(f"    head={out[:200]!r}")
        return False
    ok_all = True
    for i, (label, dst, src, n) in enumerate(CASES):
        got = out[i * stride:i * stride + 64]
        sep = out[i * stride + 64]
        want = oracle(dst, src, n)
        ok = (sep == 0x0a and got == want)
        ok_all = ok_all and ok
        if ok:
            detail = "OK"
        else:
            diffs = [j for j, (a, b) in enumerate(zip(got, want)) if a != b][:8]
            detail = f"MISMATCH sep={sep} at {diffs} (len {len(got)})"
        print(f"  {path} {label:16s} dst={dst:2d} src={src:2d} n={n:2d} : {detail}")
    return ok_all


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sa", default=str(ROOT / "zig-out" / "bin" / "sa"))
    ap.add_argument("--emit", default=str(WORK / "zz_memmove_emit"))
    args = ap.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)

    llvm_exe = WORK / "zz_memmove_llvm.exe"
    asm_s = WORK / "zz_memmove.s"
    asm_o = WORK / "zz_memmove.o"
    asm_exe = WORK / "zz_memmove_asm.exe"

    results = {}

    # LLVM path
    r = run([args.sa, "build-exe", str(SRC), "-o", str(llvm_exe)])
    if r.returncode != 0:
        print("LLVM build FAILED:", (r.stderr or r.stdout).decode(errors="replace")[:1000])
        results["LLVM"] = False
    else:
        a = run([str(llvm_exe)])
        results["LLVM"] = (a.returncode == 0) and check("LLVM", a.stdout)

    # ASM path
    steps = ([args.emit, str(SRC), str(asm_s)],
             ["as", "--64", "-o", str(asm_o), str(asm_s)],
             ["ld", "-static", "-o", str(asm_exe), str(asm_o)])
    err = None
    for argv in steps:
        r = run(argv)
        if r.returncode != 0:
            err = (r.stderr or r.stdout).decode(errors="replace")[:1000]
            break
    if err:
        print("ASM build FAILED:", err)
        results["ASM"] = False
    else:
        a = run([str(asm_exe)])
        results["ASM"] = (a.returncode == 0) and check("ASM", a.stdout)

    print("\nSUMMARY:", " ".join(f"{k}={'PASS' if v else 'FAIL'}" for k, v in results.items()))
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
