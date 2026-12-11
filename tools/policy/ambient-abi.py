#!/usr/bin/env python3
"""Compile the public-C-ABI nominal client and verify every exact outcome."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from ambient_cases import EXPORTERS, LAUNCH, MUTATORS, MODES, SATELLITE
p = argparse.ArgumentParser()
p.add_argument("archive", type=Path); p.add_argument("libdir", type=Path); p.add_argument("work", type=Path)
a = p.parse_args()
home = Path(__file__).resolve().parent
hdr = home.parents[1] / "src/runtime"
# The independent list is fixed. Signature or surface drift fails; no dynamic
# discovery can quietly delete a case from the acceptance matrix.
signatures = dict(re.findall(r"(?m)^int32_t (sa_std_process_(?:run|exec|spawn)\w*)\(([^;]*)\);$",
                             (hdr / "sa_std.h").read_text()))
if signatures.keys() != LAUNCH:
    raise SystemExit("native launch fixture requires ABI review: " + repr(signatures.keys() ^ LAUNCH))
values = dict(argv="args", argv_len="3", cwd="U(dest)", cwd_len="strlen(dest)", has_cwd="1",
              arg0="NULL", groups="NULL", chroot="NULL")
for name in ("arg0_len has_arg0 process_group has_process_group setsid create_pidfd uid has_uid gid has_gid "
             "groups_len has_groups chroot_len has_chroot").split():
    values[name] = "0"
outputs = dict(out_code="code", out_process="h", out_handle="h", out_stdin="in", out_stdout="out", out_stderr="err")
values.update({key: "&" + name for key, name in outputs.items()})
a.work.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=a.work, prefix="ambient-") as tmp:
    root = Path(tmp).resolve()
    exe = root / "owned-fixture"
    (root/"subdir").mkdir()
    code = []
    for name, args in sorted(signatures.items()):
        pars = [re.search(r"(\w+)$", p)[1] for p in args.split(", ")]
        # A nonzero initial output detects functions which deny without clearing.
        seeds = " ".join(outputs[k] + " = 77;" for k in pars if k in outputs)
        code.append(f'if (!strcmp(api, "{name}")) {{ {seeds} rc = {name}(' +
                    ", ".join(values[k] for k in pars) + "); } else")
    (root/"ambient-calls.inc").write_text("\n".join(code) + " { return 71; }\n")
    subprocess.run(["cc","-Wall","-Wextra","-Werror","-I"+str(hdr),"-I"+str(root),
                    str(home/"ambient-abi.c"),str(a.archive),"-no-pie","-Wl,--gc-sections","-L"+str(a.libdir),
                    "-Wl,-rpath,"+str(a.libdir),"-licuuc","-licudata","-lm","-lpthread","-ldl","-lz","-o",str(exe)],
                   check=True)
    for mode in MODES:
        # Do not give this fixture the runner's environment. The loader path is
        # only for the freshly linked native test executable and bundled ICU.
        env = {"SALA_FIXTURE_COLOR":"blue", "LC_ALL":"C","HOME":str(root),"TMPDIR":str(root)}
        if os.environ.get("LD_LIBRARY_PATH"): env["LD_LIBRARY_PATH"] = os.environ["LD_LIBRARY_PATH"]
        if mode == "trusted": env["SA_POLICY_ALLOW_ALL"] = "1"
        if mode == "deny": env["SA_POLICY_JSON"] = '{"permissions":{}}'
        if mode == "managed-all": env["SA_POLICY_JSON"] = json.dumps({"permissions":{
            k:{"mode":"allow"} for k in ("env","fs","net","random","run","time")}})
        if mode == "scoped": env["SA_POLICY_JSON"] = json.dumps({"permissions":{
            "env":{"allow":["SALA_FIXTURE_COLOR"]}, "run":{"allow":[str(exe)]}, "fs":{"read":["subdir"]}}})
        for api in sorted(LAUNCH | MUTATORS | EXPORTERS | SATELLITE):
            note = root / ("note-" + mode + "-" + api)
            r = subprocess.run([str(exe), mode, api, str(exe), str(note)], cwd=root, env=env,
                               capture_output=True, text=True, timeout=10)
            expected_rc = 23 if mode == "trusted" and api == "sa_std_process_exec_command_ext" else 0
            if r.returncode != expected_rc:
                raise SystemExit(f"{mode} {api}: rc={r.returncode}, expected={expected_rc}: {r.stderr}")
            if mode == "trusted" and (api in LAUNCH or api == "sa_pty_spawn"):
                cwd = root / "subdir" if "cwd" in api or "command_ext" in api else root
                if note.read_text() != f"blue\n{cwd}\n": raise SystemExit(f"incorrect child state for {api}")
            elif note.exists(): raise SystemExit(f"unexpected child note for {mode} {api}")
            print(f"PASS ambient {mode} {api}")
