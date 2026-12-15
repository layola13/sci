#!/usr/bin/env python3
"""muse 55704 env-inheritance / spawn cwd / chroot gate probe.

Native C probe linked against libsa_std.a from this tree
(zig build sa-std-static), one process per policy mode. Child is
/bin/sh writing $PROBE_SECRET|$PWD to a note file: proves env
inheritance + guest cwd when launch is allowed, and no child at all
when denied. JS guest has no env/process/chroot shims (census), so
no JS arm.

Usage: envspawn_probe_55704.py [--skip-build]
"""
import json, os, shutil, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent
work = root.parent / "probe-55704"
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
            "env": {"mode": mode}, "run": {"mode": mode}}})}
    if mode in ("env-allow", "env-audit"):
        m = "allow" if mode == "env-allow" else "audit"
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"env": {"mode": m}}})}
    if mode == "env-list-a":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "env": {"allow": ["PROBE_KEY"]}}})}
    if mode == "env-list-b":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "env": {"allow": ["PROBE_KEY", "HOME", "TMPDIR", "XDG_DATA_HOME"]}}})}
    if mode == "run-list":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "run": {"allow": ["/bin/sh"]}}})}
    if mode == "run-allow":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            "run": {"mode": "allow"}}})}
    if mode == "managed-all":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {
            k: {"mode": "allow"}
            for k in ("env", "fs", "net", "random", "run", "time")}})}
    raise ValueError(mode)

MODES = ["legacy", "deny", "ask", "env-allow", "env-audit", "env-list-a",
         "env-list-b", "run-list", "run-allow", "managed-all", "allow-all"]

if "--skip-build" not in sys.argv:
    r = subprocess.run([zig, "build", "sa-std-static"], cwd=root, env=env_base,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=570)
    print("build sa-std-static rc=", r.returncode)
    if r.returncode != 0:
        print(r.stdout[-4000:])
        raise SystemExit(2)

archive = root / "artifacts" / "sa_std" / "libsa_std.a"
if work.exists():
    shutil.rmtree(work)
(work / "subdir").mkdir(parents=True)
for name in ("envspawn_probe_55704", "envspawn_exec_probe_55704"):
    r = subprocess.run(
        [zig, "cc", "-Wall", "-Wextra", "-Werror", "-I" + str(root / "src/runtime"),
         str(root / (name + ".c")), str(archive), "-no-pie",
         "-Wl,--gc-sections", "-licuuc", "-licudata", "-lm", "-lgcc", "-lpthread", "-ldl", "-lz",
         "-o", str(work / name)],
        env=env_base, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=300)
    if r.returncode != 0:
        print(r.stdout[-4000:])
        raise SystemExit(2)

fails = total = 0
for mode in MODES:
    env = dict(env_base)
    env.update({"HOME": str(work), "TMPDIR": str(work),
                "XDG_DATA_HOME": str(work / "xdg"),
                "PROBE_KEY": "probe-value", "PROBE_SECRET": "s3cr3t-value"})
    env.pop("XDG_CONFIG_DIRS", None)
    env.update(policy_env(mode))
    r = subprocess.run([str(work / "envspawn_probe_55704"), mode, str(work)],
                       cwd=work, env=env, capture_output=True, text=True,
                       timeout=60)
    for line in r.stdout.splitlines():
        if line.startswith("PASS "):
            total += 1
        elif line.startswith("FAIL "):
            total += 1; fails += 1
            print(mode, line)
    print(mode, "rc=", r.returncode, r.stdout.strip().splitlines()[-1:]
          if r.stdout.strip() else r.stderr[-500:])

# exec_command_ext arm: denial returns 10 (probe exit 0); trusted
# replaces process with /bin/true (exit 0, no exec_rc line).
for mode in ("legacy", "managed-all", "run-list", "allow-all"):
    env = dict(env_base); env.update(policy_env(mode))
    r = subprocess.run([str(work / "envspawn_exec_probe_55704")],
                       cwd=work, env=env, capture_output=True, text=True,
                       timeout=60)
    total += 1
    ok = r.returncode == 0 and (mode == "allow-all") == ("exec_rc" not in r.stdout)
    if not ok:
        fails += 1
        print("FAIL exec_ext", mode, r.returncode, r.stdout, r.stderr[-300:])
    else:
        print("PASS exec_ext", mode)

print(f"PROBE total={total} fails={fails}")
raise SystemExit(1 if fails else 0)
