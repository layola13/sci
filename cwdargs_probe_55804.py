#!/usr/bin/env python3
"""muse 55804 current_dir/exe/args gate probe. Native C probe linked
against libsa_std.a from this tree, one process per policy mode.
Usage: cwdargs_probe_55804.py [--skip-build]"""
import json, os, shutil, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent
work = root.parent / "probe-55804"
zig = "/home/ctyun/.local/zig-0.17.1/zig"
env_base = {k: v for k, v in os.environ.items()
            if not (k.startswith("SA_POLICY_") or k == "SA_AUDIT_FILE")}
env_base["PATH"] = "/home/ctyun/.local/zig-0.17.1:" + env_base.get("PATH", "")

def policy_env(mode):
    if mode == "legacy":
        return {}
    if mode == "allow-all":
        return {"SA_POLICY_ALLOW_ALL": "1"}
    if mode in ("deny", "ask"):
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "env": {"mode": mode}, "fs": {"mode": mode}}})}
    if mode in ("env-allow", "env-audit"):
        m = "allow" if mode == "env-allow" else "audit"
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"env": {"mode": m}}})}
    if mode == "env-list":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "env": {"allow": ["HOME", "PWD"]}}})}
    if mode == "fs-allow":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "fs": {"mode": "allow"}}})}
    if mode == "managed-all":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            k: {"mode": "allow"}
            for k in ("env", "fs", "net", "random", "run", "time")}})}
    raise ValueError(mode)

MODES = ["legacy", "deny", "ask", "env-allow", "env-audit", "env-list",
         "fs-allow", "managed-all", "allow-all"]

if "--skip-build" not in sys.argv:
    r = subprocess.run([zig, "build", "sa-std-static"], cwd=root, env=env_base,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=570)
    print("build sa-std-static rc=", r.returncode)
    if r.returncode != 0:
        print(r.stdout[-4000:]); raise SystemExit(2)

archive = root / "artifacts" / "sa_std" / "libsa_std.a"
if work.exists():
    shutil.rmtree(work)
work.mkdir(parents=True)
r = subprocess.run(
    [zig, "cc", "-Wall", "-Wextra", "-Werror", "-I" + str(root / "src/runtime"),
     str(root / "cwdargs_probe_55804.c"), str(archive), "-no-pie",
     "-Wl,--gc-sections", "-licuuc", "-licudata", "-lm", "-lgcc",
     "-lpthread", "-ldl", "-lz", "-o", str(work / "cwdargs_probe_55804")],
    env=env_base, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    text=True, timeout=300)
if r.returncode != 0:
    print(r.stdout[-4000:]); raise SystemExit(2)

fails = total = 0
for mode in MODES:
    env = dict(env_base); env.update(policy_env(mode))
    r = subprocess.run([str(work / "cwdargs_probe_55804"), mode],
                       cwd=work, env=env, capture_output=True, text=True,
                       timeout=60)
    for line in r.stdout.splitlines():
        if line.startswith("PASS "):
            total += 1
        elif line.startswith("FAIL "):
            total += 1; fails += 1; print(mode, line)
    print(mode, "rc=", r.returncode,
          r.stdout.strip().splitlines()[-1:] if r.stdout.strip()
          else r.stderr[-500:])
print(f"PROBE total={total} fails={fails}")
raise SystemExit(1 if fails else 0)
