#!/usr/bin/env python3
"""muse 55204: JS mirror run-normalization checks against the actual
embedded chunk (same extraction as tools/policy/js-gate.py)."""
import json, os, subprocess
from pathlib import Path
root = Path("/media/vdb/ruili/55204/sci")
chunk = "\n".join(
    s.lstrip()[2:]
    for s in (root / "src/emit_js/runtime_policy.zig").read_text().splitlines()
    if s.lstrip().startswith(chr(92) * 2)
)
env = {k: v for k, v in os.environ.items() if not (k.startswith("SA_POLICY_") or k == "SA_AUDIT_FILE")}
env["SA_POLICY_JSON"] = json.dumps({"permissions": {
    "run": {"allow": ["/bin/sh", "sh", "./tool"]},
    "env": {"allow": ["TZ"]},
}})
cases = [
    ("run", "/bin/./sh", True),
    ("run", "/usr/../bin/sh", True),
    ("run", "/bin/SH", False),      # POSIX case stays significant
    ("run", "sh", True),            # bare grant, bare program
    ("run", "./sh", False),         # bare grant never covers cwd path
    ("run", "tool", False),         # cwd grant never covers bare name
    ("run", "x/../tool", True),
    ("env", "TZ", True),            # env stays exact
    ("env", "tz", False),
]
script = chunk + "\n"
for cat, value, expected in cases:
    script += (
        f"if (__sa_policy.check({json.dumps(cat)}, {{kind: 'str', value: {json.dumps(value)}}}) !== {json.dumps(expected)}) "
        f"{{ console.error('FAIL ' + {json.dumps(cat + ' ' + value)}); process.exit(1); }}\n"
        f"console.log('OK {cat} {value} -> {expected}');\n"
    )
r = subprocess.run(["node", "-e", script], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
print(r.stdout, end="")
print(r.stderr, end="")
print("js_probe_rc=", r.returncode)
raise SystemExit(r.returncode)
