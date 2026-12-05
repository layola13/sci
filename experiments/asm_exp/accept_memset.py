#!/usr/bin/env python3
"""Minimal regression for the SA memset primitive (task 52).

Usage: accept_memset.py <path-to-sa-binary> [workdir]

Compiles experiments/asm_exp/memset_min.sa with the given compiler, runs the
produced executable, and asserts the three in-program checks pass (rc=0):
  * n=0 is a no-op (all 32 pre-filled bytes unchanged);
  * n=7 (non-aligned) fill matches a byte-by-byte oracle;
  * n=8192 fill matches a byte-by-byte oracle.
Prints MEMSET_ACCEPT yes / no; exits 0 only on yes.
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "memset_min.sa")
sa = os.path.abspath(sys.argv[1])
work = sys.argv[2] if len(sys.argv) > 2 else tempfile.mkdtemp(prefix="memset-accept-")
os.makedirs(work, exist_ok=True)

env = dict(os.environ)
env.pop("SA_PLUGIN_DEV", None)
env["SLA_NO_FRESHNESS_CACHE"] = "1"

exe = os.path.join(work, "memset_min")
cp = subprocess.run([sa, "build-exe", SRC, "-o", exe, "--release-fast"],
                    env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
if cp.returncode != 0:
    print("MEMSET_ACCEPT no (build failed)")
    sys.stdout.write(cp.stdout.decode("utf-8", "replace"))
    sys.exit(1)

rc = subprocess.run([exe], env=env).returncode
print(f"MEMSET_ACCEPT {'yes' if rc == 0 else 'no'} (run rc={rc})")
sys.exit(0 if rc == 0 else 1)
