#!/usr/bin/env python3
"""Exercise only ordinary, short-lived, owner-created regular files."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

ap=argparse.ArgumentParser()
ap.add_argument("archive", type=Path)
ap.add_argument("libdir", type=Path)
ap.add_argument("work", type=Path)
o=ap.parse_args()
home=Path(__file__).resolve().parent
o.work.mkdir(parents=True,exist_ok=True)
with tempfile.TemporaryDirectory(dir=o.work,prefix="content-scope-") as stage:
    root=Path(stage)
    exe=root/"check"
    env={k:v for k,v in os.environ.items() if not k.startswith("SA_POLICY_") and k!="SA_AUDIT_FILE"}
    env["TMPDIR"]=str(root)
    subprocess.run(["cc","-Wall","-Wextra","-Werror","-I"+str(home.parents[1]/"src/runtime"),
                    str(home/"content-scope.c"),str(o.archive),"-no-pie","-Wl,--gc-sections",
                    "-L"+str(o.libdir),"-licuuc","-licudata","-lm","-lpthread","-ldl","-lz","-o",str(exe)],
                   check=True,env=env)
    for mode in ("missing","deny","unbound","scoped","managed","trusted","wrong-object","unconfigured"):
        case=root/mode
        (case/"directory").mkdir(parents=True)
        (case/"approved.txt").write_bytes(b"hello\n")
        (case/"another.txt").write_bytes(b"another\n")
        (case/"directory/note").write_bytes(b"child\n")
        (case/"chapter.txt").write_bytes(bytes(65 + i%23 for i in range(11001)))
        e=env.copy()
        if mode=="deny": e["SA_POLICY_JSON"]='{"permissions":{"fs":{"mode":"deny"}}}'
        if mode=="managed": e["SA_POLICY_JSON"]='{"permissions":{"fs":{"mode":"allow"}}}'
        if mode=="trusted": e["SA_POLICY_ALLOW_ALL"]="1"
        if mode in ("scoped","unbound","wrong-object"):
            e["SA_POLICY_JSON"]=json.dumps({"permissions":{"fs":{"mode":"allow-list","read":["approved.txt","chapter.txt","directory"]}}})
        fd=None
        second=None
        try:
            if mode in ("scoped","wrong-object","unconfigured"):
                p=case/("another.txt" if mode=="wrong-object" else "approved.txt")
                fd=os.open(p,os.O_RDONLY)
                os.lseek(fd,3,os.SEEK_SET)
                e["SA_POLICY_READ_FDS"]=str(fd)
                if mode=="scoped":
                    second=os.open(case/"chapter.txt",os.O_RDONLY)
                    os.lseek(second,22,os.SEEK_SET)
                    e["SA_POLICY_READ_FDS"]+=f",{second}"
            r=subprocess.run([str(exe),mode],cwd=case,env=e,pass_fds=tuple(v for v in (fd,second) if v is not None),
                             stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=10)
            if mode in ("wrong-object","unconfigured"):
                if r.returncode!=2 or "[sa-policy]" not in r.stdout or "PASS content" in r.stdout:
                    raise SystemExit(f"{mode} startup: rc={r.returncode}\n{r.stdout}")
                print("PASS content "+mode+" startup-rejected",flush=True)
            else:
                if r.returncode!=0: raise SystemExit(f"{mode}: rc={r.returncode}\n{r.stdout}")
                print(r.stdout,end="",flush=True)
            if fd is not None and os.lseek(fd,0,os.SEEK_CUR)!=3:
                raise SystemExit("broker's file offset changed")
        finally:
            if fd is not None: os.close(fd)
            if second is not None:
                if os.lseek(second,0,os.SEEK_CUR)!=22: raise SystemExit("second broker offset moved")
                os.close(second)
