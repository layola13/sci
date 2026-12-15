#!/usr/bin/env python3
"""muse 55666 cookie double-side gate probe.

Native: cookie_gate_55666.c linked against libsa_std.a built from this
tree (zig build sa-std-static), one process per policy mode.
JS: the real embedded policy chunk (runtime_policy.zig) plus the real
sa_cookie_jar_load/save shim functions extracted from shims_cookie.zig,
run in node with stubbed memory/jar helpers; the fs calls and the gate
call are the shipped code.

Usage: cookie_probe_55666.py [--skip-build]
"""
import json, os, re, shutil, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent
work = root.parent / "probe-55666"
zig = "/home/ctyun/.local/zig-0.17.1/zig"
env_base = {k: v for k, v in os.environ.items()
            if not (k.startswith("SA_POLICY_") or k == "SA_AUDIT_FILE")}
env_base["HOME"] = "/root"
env_base["PATH"] = "/home/ctyun/.local/zig-0.17.1:" + env_base.get("PATH", "")

NETSCAPE = ".example.com\tTRUE\t/\tFALSE\t0\tsid\tabc\n"

def make_fixture(base: Path):
    if base.exists():
        shutil.rmtree(base)
    (base / "grant" / "sub").mkdir(parents=True)
    (base / "outside").mkdir(parents=True)
    (base / "grant" / "cookies.txt").write_text(NETSCAPE)
    (base / "grant" / "exact.txt").write_text(NETSCAPE)
    (base / "outside" / "secret.txt").write_text(NETSCAPE)
    (base / "outside" / "target.txt").write_text("ORIGINAL\n")
    os.symlink("../outside", base / "grant" / "linkdir")
    os.symlink("../outside/secret.txt", base / "grant" / "leaf_link")
    os.symlink("../outside/target.txt", base / "grant" / "write_link")

def policy_env(mode, fixture):
    g = str(fixture / "grant")
    exact = str(fixture / "grant" / "exact.txt")
    if mode == "legacy":
        return {}
    if mode == "allow-all":
        return {"SA_POLICY_ALLOW_ALL": "1"}
    if mode in ("deny", "ask", "allow", "audit"):
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"fs": {"mode": mode}}})}
    if mode == "allow-list":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"fs": {"read": [g], "write": [g]}}})}
    if mode == "exact":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"fs": {"read": [exact], "write": [exact]}}})}
    if mode == "read-only":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"fs": {"read": [g], "write": []}}})}
    if mode == "write-only":
        return {"SA_POLICY_JSON": json.dumps({"permissions": {"fs": {"read": [], "write": [g]}}})}
    raise ValueError(mode)

MODES = ["legacy", "deny", "ask", "allow", "audit", "allow-all",
         "allow-list", "exact", "read-only", "write-only"]

fails = 0
total = 0

def tally(stdout):
    global fails, total
    for line in stdout.splitlines():
        if line.startswith("PASS "):
            total += 1
        elif line.startswith("FAIL "):
            total += 1
            fails += 1

# ---- native ----
if "--skip-build" not in sys.argv:
    r = subprocess.run([zig, "build", "sa-std-static"], cwd=root, env=env_base,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=570)
    print("build sa-std-static rc=", r.returncode)
    if r.returncode != 0:
        print(r.stdout[-4000:])
        raise SystemExit(2)
archive = root / "artifacts" / "sa_std" / "libsa_std.a"
work.mkdir(parents=True, exist_ok=True)
check = work / "check"
r = subprocess.run([zig, "cc", "-Wall", "-Wextra", "-Werror",
                    "-I" + str(root / "src" / "runtime"),
                    str(root / "cookie_gate_55666.c"), str(archive),
                    "-no-pie", "-Wl,--gc-sections",
                    "-licuuc", "-licudata", "-lm", "-lgcc", "-lpthread", "-ldl", "-lz",
                    "-o", str(check)],
                   env=env_base, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=300)
print("build native probe rc=", r.returncode)
if r.returncode != 0:
    print(r.stdout[-4000:])
    raise SystemExit(2)

for mode in MODES:
    fixture = work / ("native-" + mode)
    make_fixture(fixture)
    env = dict(env_base)
    env.update(policy_env(mode, fixture))
    r = subprocess.run([str(check), mode, str(fixture)], cwd=fixture, env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
    print(r.stdout, end="")
    tally(r.stdout)

# ---- JS: real policy chunk + real shim functions ----
chunk = "\n".join(
    s.lstrip()[2:]
    for s in (root / "src/emit_js/runtime_policy.zig").read_text().splitlines()
    if s.lstrip().startswith(chr(92) * 2)
)
shim_src = (root / "src/emit_js/shims_cookie.zig").read_text()
shim_js = "\n".join(
    s.lstrip()[2:]
    for s in shim_src.splitlines()
    if s.lstrip().startswith(chr(92) * 2)
)
def extract_fn(name):
    m = re.search(r"function " + name + r"\b.*?\n\}\n", shim_js, re.S)
    if not m:
        raise SystemExit("shim function not found: " + name)
    return m.group(0)

harness = """
function __sa_num(x) { return x; }
function __sa_store_i64(slot, v) { slot.v = v; }
function __sa_mem_bytes(p, l) { return new TextEncoder().encode(p); }
function __sa_node_builtin(name) { return require(name); }
globalThis.__sa_jsnet = {
  jarGet: function (n) { return n === 1 ? {} : null; },
  bToStr: function (b) { return new TextDecoder().decode(b); },
  jarLoad: function (j, data) {
    const s = new TextDecoder().decode(data);
    return s.includes("sid") ? { loaded: 1 } : { error: "bad" };
  },
  jarSaveText: function (j) { return new TextEncoder().encode(".example.com\\tTRUE\\t/\\tFALSE\\t0\\tsid\\tabc\\n"); },
  ckErrSet: function (e) {},
};
""" + extract_fn("sa_cookie_jar_load") + extract_fn("sa_cookie_jar_save") + """
let __fails = 0, __total = 0;
function expect(label, got, want) {
  __total++;
  if (got === want) console.log("PASS js " + MODE + " " + label + " rc=" + got);
  else { console.log("FAIL js " + MODE + " " + label + " rc=" + got + " want=" + want); __fails++; }
}
function expectTrue(label, cond) {
  __total++;
  if (cond) console.log("PASS js " + MODE + " " + label);
  else { console.log("FAIL js " + MODE + " " + label); __fails++; }
}
const fs = require("node:fs");
function load(rel) { const p = ROOT + "/" + rel; const slot = { v: 999n }; const rc = sa_cookie_jar_load(1, p, p.length, slot); return [rc, slot.v]; }
function save(rel) { const p = ROOT + "/" + rel; return sa_cookie_jar_save(1, p, p.length); }
if (MODE === "legacy" || MODE === "deny" || MODE === "ask") {
  expect("load-grant", load("grant/cookies.txt")[0], 10);
  expect("save-grant-new", save("grant/new.txt"), 10);
  expectTrue("save-grant-new-absent", !fs.existsSync("grant/new.txt"));
  expect("load-outside", load("outside/secret.txt")[0], 10);
  expect("save-outside-new", save("outside/new.txt"), 10);
  expectTrue("save-outside-new-absent", !fs.existsSync("outside/new.txt"));
} else if (MODE === "allow" || MODE === "audit" || MODE === "allow-all") {
  const r = load("grant/cookies.txt");
  expect("load-grant", r[0], 0);
  expectTrue("load-grant-loaded1", r[1] === 1n);
  expect("load-leaf-link", load("grant/leaf_link")[0], 0);
  expect("save-grant-new", save("grant/new.txt"), 0);
  expectTrue("save-grant-new-exists", fs.readFileSync("grant/new.txt", "utf8").includes("sid"));
  expect("save-write-link", save("grant/write_link"), 0);
  expectTrue("save-write-link-followed", fs.readFileSync("outside/target.txt", "utf8").includes("sid"));
  expect("load-missing", load("grant/missing.txt")[0], 6);
} else if (MODE === "allow-list") {
  expect("load-grant", load("grant/cookies.txt")[0], 0);
  expect("load-sub-missing-io", load("grant/sub/missing.txt")[0], 6);
  expect("load-linkdir-escape", load("grant/linkdir/secret.txt")[0], 10);
  expect("load-leaf-link", load("grant/leaf_link")[0], 10);
  expect("load-outside", load("outside/secret.txt")[0], 10);
  expect("save-grant-new", save("grant/new.txt"), 0);
  expectTrue("save-grant-new-exists", fs.readFileSync("grant/new.txt", "utf8").includes("sid"));
  expect("save-sub-new", save("grant/sub/new.txt"), 0);
  expect("save-linkdir-escape", save("grant/linkdir/new.txt"), 10);
  expectTrue("save-linkdir-absent", !fs.existsSync("outside/new.txt"));
  expect("save-write-link", save("grant/write_link"), 10);
  expectTrue("save-write-link-unchanged", fs.readFileSync("outside/target.txt", "utf8").includes("ORIGINAL"));
  expect("save-outside-new", save("outside/new2.txt"), 10);
  expectTrue("save-outside-absent", !fs.existsSync("outside/new2.txt"));
  expect("save-grant-existing", save("grant/cookies.txt"), 0);
} else if (MODE === "exact") {
  expect("load-exact", load("grant/exact.txt")[0], 0);
  expect("load-grant-other", load("grant/cookies.txt")[0], 10);
  expect("save-exact", save("grant/exact.txt"), 0);
  expect("save-grant-other", save("grant/other.txt"), 10);
  expectTrue("save-grant-other-absent", !fs.existsSync("grant/other.txt"));
} else if (MODE === "read-only") {
  expect("load-grant", load("grant/cookies.txt")[0], 0);
  expect("save-grant-new", save("grant/new.txt"), 10);
  expectTrue("save-grant-new-absent", !fs.existsSync("grant/new.txt"));
} else if (MODE === "write-only") {
  expect("load-grant", load("grant/cookies.txt")[0], 10);
  expect("save-grant-new", save("grant/new.txt"), 0);
  expectTrue("save-grant-new-exists", fs.readFileSync("grant/new.txt", "utf8").includes("sid"));
}
console.log("js " + MODE + " " + (__total - __fails) + "/" + __total + " fails=" + __fails);
process.exit(__fails ? 1 : 0);
"""

for mode in MODES:
    fixture = work / ("js-" + mode)
    make_fixture(fixture)
    env = dict(env_base)
    env.update(policy_env(mode, fixture))
    script = chunk + "\nconst MODE = " + json.dumps(mode) + ";\nconst ROOT = " + json.dumps(str(fixture)) + ";\n" + harness
    r = subprocess.run(["node", "-e", script], cwd=fixture, env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
    print(r.stdout, end="")
    tally(r.stdout)

print(f"probe {total - fails}/{total} fails={fails}")
raise SystemExit(1 if fails else 0)
