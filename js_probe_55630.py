#!/usr/bin/env python3
"""muse 55630: JS bound residual probe against the actual embedded
policy chunk (same extraction as tools/policy/js-gate.py) plus static
gate-presence checks for the JS fs shims that native already gates
(sa_std_fs_exists, TLS CA file) but JS left ungated."""
import json, os, shutil, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent
chunk = "\n".join(
    s.lstrip()[2:]
    for s in (root / "src/emit_js/runtime_policy.zig").read_text().splitlines()
    if s.lstrip().startswith(chr(92) * 2)
)
base = root.parent / "probe-tree"
if base.exists():
    shutil.rmtree(base)
grant = base / "grant"
outside = base / "outside"
(grant / "sub").mkdir(parents=True)
outside.mkdir(parents=True)
(grant / "file.txt").write_text("inside\n")
(grant / "sub" / "deep.txt").write_text("deep\n")
(outside / "secret.txt").write_text("secret\n")
os.symlink(outside, grant / "linkdir")
os.symlink(outside / "secret.txt", grant / "leaf_link")
os.symlink(grant / "file.txt", grant / "inner_link")
os.symlink(grant, base / "rootlink")
os.symlink(grant / "file.txt", grant / "write_link")

fails = []
total = 0

def run_cases(label, env_extra, cases, cwd=None):
    global total
    env = {k: v for k, v in os.environ.items()
           if not (k.startswith("SA_POLICY_") or k == "SA_AUDIT_FILE")}
    env.update(env_extra)
    script = chunk + "\nlet __fails = 0;\n"
    for path, write, expected in cases:
        total += 1
        script += (
            f"if (__sa_policy_fs({json.dumps(str(path))}, {json.dumps(write)}) !== {json.dumps(expected)}) "
            f"{{ console.log('FAIL {label} ' + {json.dumps(str(path))} + ' write=' + {json.dumps(write)}"
            f" + ' expected=' + {json.dumps(expected)}); __fails++; }} "
            f"else console.log('OK {label} ' + {json.dumps(str(path))} + ' -> ' + {json.dumps(expected)});\n"
        )
    script += "process.exit(__fails ? 1 : 0);\n"
    r = subprocess.run(["node", "-e", script], env=env, cwd=cwd,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    print(r.stdout, end="")
    if r.stderr:
        print(r.stderr, end="", file=sys.stderr)
    nfail = r.stdout.count("FAIL ")
    if r.returncode != 0 and nfail == 0:
        nfail = len(cases)
    fails.extend([label] * nfail)

g = str(grant)
allow_list = {"SA_POLICY_JSON": json.dumps({"permissions": {
    "fs": {"read": [g], "write": [g]}}})}
run_cases("allow-list", allow_list, [
    (grant / "file.txt", False, True),
    (grant / "sub" / "deep.txt", False, True),
    (grant / "linkdir" / "secret.txt", False, False),   # dir link escape
    (grant / "leaf_link", False, False),                # leaf link escape
    (grant / "inner_link", False, False),               # no_symlinks parity
    (grant / "linkdir" / "new.txt", True, False),       # write escape
    (grant / "write_link", True, False),                # write leaf link
    (grant / "new.txt", True, True),                    # create in grant
    (grant / "sub" / "new.txt", True, True),
    (grant / "missing.txt", False, True),               # missing leaf: IO decides, not denial
    (grant / "sub" / ".." / "linkdir" / "secret.txt", False, False),
    (str(grant) + "/./sub/../file.txt", False, True),
    (base / "grant2" / "file.txt", False, False),       # sibling prefix
    (outside / "secret.txt", False, False),
])

exact = {"SA_POLICY_JSON": json.dumps({"permissions": {
    "fs": {"read": [str(grant / "file.txt")], "write": []}}})}
run_cases("exact-file", exact, [
    (grant / "file.txt", False, True),
    (str(grant / "file.txt") + "/sub", False, False),   # exact grant, no subtree
    (grant / "other.txt", False, False),
])

rootlink = {"SA_POLICY_JSON": json.dumps({"permissions": {
    "fs": {"read": [str(base / "rootlink")], "write": []}}})}
run_cases("rootlink", rootlink, [
    (base / "rootlink" / "file.txt", False, False),     # install-root link rejects
])

relative = {"SA_POLICY_JSON": json.dumps({"permissions": {
    "fs": {"read": ["grant"], "write": ["grant"]}}})}
run_cases("relative", relative, [
    ("grant/file.txt", False, True),
    ("grant/linkdir/secret.txt", False, False),
], cwd=str(base))

for label, mode, expected in [("deny", "deny", False), ("ask", "ask", False),
                              ("allow", "allow", True), ("audit", "audit", True)]:
    run_cases(label, {"SA_POLICY_JSON": json.dumps({"permissions": {
        "fs": {"mode": mode}}})},
        [(grant / "linkdir" / "secret.txt", False, expected)])

run_cases("allow-all", {"SA_POLICY_ALLOW_ALL": "1"},
          [(grant / "linkdir" / "secret.txt", False, True)])
run_cases("legacy", {}, [(grant / "file.txt", False, False)])

# Static gate presence: native gates exists (std_fs.zig) and TLS CA
# collection (55532 scoped_file); JS shims must call the fs gate.
for label, rel in [
    ("exists-gate", "src/emit_js/shims_std_fs_compress_multipart.zig"),
    ("tls-ca-gate", "src/emit_js/shims_std_udp_ssh_tls.zig"),
    ("tls-resolve-gate", "src/emit_js/runtime_net_sockets_tls.zig"),
]:
    total += 1
    if "__sa_policy_fs" in (root / rel).read_text():
        print(f"OK {label} present in {rel}")
    else:
        print(f"FAIL {label} missing in {rel}")
        fails.append(label)

print(f"probe {total - len(fails)}/{total} fails={len(fails)}")
raise SystemExit(1 if fails else 0)
