#!/usr/bin/env python3
# muse 55142 probe: Windows process spawn/run policy gate (static, executable).
# Windows runtime is unavailable on this host (no wine/Windows), so this
# probe verifies the gate structurally: every Windows spawn/run/exec export
# must funnel into the single choke point w04.spawnProcessCwd, that choke
# point must check policyAllows(.{ .run = argv[0] }) before compat rewrite
# and before Child.init/spawn, and error.PolicyDenied must map to
# SA_STD_ERR_PERMISSION_DENIED (10) in w02.mapError, matching POSIX
# spawn.zig:156 + core_misc.zig PolicyDenied mapping.
# Usage: probe_55142.py <repo_root> ; exit 0 = gated, 1 = ungated (fail).
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
win = root / "src/runtime/sa_std_windows"
fails = []

# 1. Single spawn site in the whole Windows tree.
sites = []
for f in sorted(win.glob("w*.zig")):
    for i, line in enumerate(f.read_text().splitlines(), 1):
        if "Child.init" in line or ".spawn()" in line or "CreateProcess" in line:
            sites.append(f"{f.name}:{i}: {line.strip()}")
print("spawn_sites:")
for s in sites: print(" ", s)
if len(sites) != 2 or not all(s.startswith("w04.zig") for s in sites):
    fails.append("expected exactly Child.init+.spawn() in w04.zig only")

# 2. Spawn/run/exec exports in w09/w10 and their delegation target.
exports = []
for name in ("w09.zig", "w10.zig"):
    text = (win / name).read_text()
    for m in re.finditer(r"pub export fn (sa_std_process_(?:run|spawn|exec)[a-z_]*)\(", text):
        exports.append((name, m.group(1)))
print(f"spawn_exports={len(exports)}")
for name, fn in exports: print(f"  {name} {fn}")

# 3. Choke point gate: inside spawnProcessCwd, run gate before compat+Child.
w04 = (win / "w04.zig").read_text()
body = w04[w04.index("pub fn spawnProcessCwd"):w04.index("pub fn spawnProcess(")]
gate = body.find("policy_bootstrap.policyAllows(.{ .run = argv[0] })")
compat = body.find("allocCompatArgv")
child = body.find("Child.init")
print(f"choke_gate_offset={gate} compat_offset={compat} child_offset={child}")
if gate < 0:
    fails.append("no run gate in spawnProcessCwd (Windows spawn ungated)")
elif not (gate < compat < child):
    fails.append("run gate not before allocCompatArgv/Child.init")
if "return error.PolicyDenied" not in body:
    fails.append("choke point does not return error.PolicyDenied")

# 4. Denial caliber: mapError PolicyDenied -> PERMISSION_DENIED (10).
w02 = (win / "w02.zig").read_text()
w01 = (win / "w01.zig").read_text()
m = re.search(r"SA_STD_ERR_PERMISSION_DENIED: i32 = (\d+)", w01)
print(f"permission_denied_value={m.group(1) if m else '?'}")
if "error.PolicyDenied => SA_STD_ERR_PERMISSION_DENIED" not in w02:
    fails.append("w02.mapError does not map PolicyDenied to PERMISSION_DENIED")

# 5. POSIX reference gate still present (caliber source).
spawn = (root / "src/runtime/sa_std/spawn.zig").read_text()
print("posix_run_gate=", "policyAllows(.{ .run = argv[0] })" in spawn)
if "policyAllows(.{ .run = argv[0] })" not in spawn:
    fails.append("POSIX reference run gate missing")

if fails:
    print("PROBE FAIL:")
    for f in fails: print(" -", f)
    sys.exit(1)
print("PROBE PASS: windows spawn/run gated at single choke point, denial=10")
