#!/usr/bin/env python3
"""muse 55177: JS mirror normalization checks against the actual
embedded chunk (same extraction as tools/policy/js-gate.py)."""
import json, os, subprocess
from pathlib import Path
root = Path("/media/vdb/ruili/55177/sci")
chunk = "\n".join(
    s.lstrip()[2:]
    for s in (root / "src/emit_js/runtime_policy.zig").read_text().splitlines()
    if s.lstrip().startswith(chr(92) * 2)
)
env = {k: v for k, v in os.environ.items() if not (k.startswith("SA_POLICY_") or k == "SA_AUDIT_FILE")}
env["SA_POLICY_JSON"] = json.dumps({"permissions": {"fs": {"read": ["/srv/data", ""], "write": []}}})
cases = [
    ("/srv/data/file", True),
    ("/srv/data/../secret", False),
    ("/srv//./data/file", True),
    ("/etc/passwd", False),          # empty entry grants nothing
    ("/SRV/DATA/file", False),       # POSIX case stays significant
    ("/srv/data\\file", False),      # POSIX backslash is a filename char
]
script = chunk + "\n"
for path, expected in cases:
    script += (
        f"if (__sa_policy_fs({json.dumps(path)}, false) !== {json.dumps(expected)}) "
        f"{{ console.error('FAIL ' + {json.dumps(path)}); process.exit(1); }}\n"
        f"console.log('OK {path} -> {expected}');\n"
    )
r = subprocess.run(["node", "-e", script], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
print(r.stdout, end="")
print(r.stderr, end="")
print("js_probe_rc=", r.returncode)
raise SystemExit(r.returncode)
