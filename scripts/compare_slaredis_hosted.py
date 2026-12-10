#!/usr/bin/env python3
"""Compare known, same-input Linux slaredis releases using ordinary local traffic.
Use a new work-disk output directory per run. No remote-host option.
Optional /proc I/O accounting is a *separate* diagnostic, not a scored run.
"""
import argparse
import csv
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import shutil
import socket
import subprocess
import time
from check_slaredis_hosted_resp import command

TRIPLES = (("asm","trial","llvm"),("llvm","trial","asm"),("trial","llvm","asm"),("asm","llvm","trial"))
PAIRS = (("asm","llvm"),("llvm","asm"))
WORDS = {"GET":("GET","benchkey"), "SET":("SET","benchkey","abc"), "INCR":("INCR","benchcount")}
READY = ((("SET","testprobe","x"),b"OK"), (("GET","testprobe"),b"x"), (("INCR","testcount"),1),
         (("INCR","testcount"),2), (("SET","benchkey","abc"),b"OK"))


def cpulist(s):
    return {int(i) for i in s.split(",")}


def snapshot(pid, account):
    p=Path("/proc")/str(pid)
    # comm may contain spaces or parentheses; fields after its final ')' start at #3.
    f=(p/"stat").read_text().rsplit(")",1)[1].split()
    stats={"user_s":int(f[11])/os.sysconf("SC_CLK_TCK"),"system_s":int(f[12])/os.sysconf("SC_CLK_TCK")}
    if account:
        for line in (p/"io").read_text().splitlines():
            key,val=line.split(":")
            if key in ("rchar","wchar","syscr","syscw","read_bytes","write_bytes"):
                stats[key]=int(val)
    return stats


def controls(port, cmds):
    with socket.create_connection(("127.0.0.1",port),timeout=3) as conn,conn.makefile("rb") as f:
        for words, expected in cmds:
            command(conn,f,words,expected)


def read_rows(run, work):
    work.with_suffix(".stdout").write_text(run.stdout)
    work.with_suffix(".stderr").write_text(run.stderr)
    run.check_returncode()
    if any(s and not s.startswith("WARNING: Could not fetch server CONFIG") for s in run.stderr.splitlines()):
        raise RuntimeError("unexpected client stderr; see "+str(work))
    rows=list(csv.DictReader(io.StringIO(run.stdout)))
    if len(rows)!=1 or not {"rps","p99_latency_ms"} <= rows[0].keys() or not float(rows[0]["rps"])>0:
        raise RuntimeError("unexpected client result; see "+str(work))
    return rows[0]


def arm(a,binary,work,order,bench,server_cpus,client_cpus):
    work.mkdir()
    with socket.socket() as sock:
        sock.bind(("127.0.0.1",0));port=sock.getsockname()[1]
    env=dict(os.environ,SLAREDIS_HOST="127.0.0.1",SLAREDIS_PORT=str(port),SA_POLICY_ALLOW_ALL="1")
    for k in ("SLAREDIS_AOF_PATH","SLAREDIS_AOF_FSYNC","SLAREDIS_PASSWORD","SLAREDIS_LOOP_MODEL","SA_TASK_CARRIERS"):
        env.pop(k,None)
    if a.model=="poll":env["SLAREDIS_LOOP_MODEL"]="poll"
    with (work/"server.log").open("wb") as log:
        server=subprocess.Popen([binary],cwd=work,env=env,stdout=log,stderr=log,
                                preexec_fn=lambda:os.sched_setaffinity(0,server_cpus))
    try:
        for _ in range(120):
            if server.poll() is not None:raise RuntimeError("server failed to start")
            try:controls(port,READY);break
            except ConnectionRefusedError:time.sleep(.025)
        else:raise RuntimeError("server never ready")
        data={"order":order,"mode":a.model,"command":a.command,"utc":time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime()),
              "server_cpus":sorted(server_cpus),"client_cpus":sorted(client_cpus),"io_diagnostic":a.io_diagnostic,
              "threads":next(int(l.split()[1]) for l in Path(f"/proc/{server.pid}/status").read_text().splitlines() if l.startswith("Threads:")),
              "load_before":Path("/proc/loadavg").read_text().split()[:3]}
        for phase,n in (("warmup",800),("timed",a.requests)):
            argv=[bench,"-h","127.0.0.1","-p",str(port),"-c","50","-P","16","--csv","--precision","3","-n",str(n),*WORDS[a.command]]
            b=snapshot(server.pid,a.io_diagnostic);start=time.monotonic()
            r=subprocess.run(argv,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=120,text=True,
                             preexec_fn=lambda:os.sched_setaffinity(0,client_cpus))
            elapsed=time.monotonic()-start;e=snapshot(server.pid,a.io_diagnostic)
            row=read_rows(r,work/phase)
            if phase=="timed":
                data.update(requests=n,elapsed_s=elapsed,client=row,delta={k:e[k]-v for k,v in b.items()})
        controls(port,[(("GET","benchcount" if a.command=="INCR" else "benchkey"),
                         str(a.requests+800).encode() if a.command=="INCR" else b"abc")])
        if server.poll() is not None:raise RuntimeError("server exited after control")
        data["verified_postcondition"]=True
        (work/"result.json").write_text(json.dumps(data,indent=2)+"\n")
        print(work.name,"PASS",data["client"]["rps"],data["client"]["p99_latency_ms"],data["delta"],flush=True)
    finally:
        if server.poll() is None:server.terminate()
        try:server.wait(timeout=4)
        except subprocess.TimeoutExpired:server.kill();server.wait()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("asm","llvm","out"):p.add_argument("--"+k,type=Path,required=True)
    p.add_argument("--trial",type=Path);p.add_argument("--bench",default="redis-benchmark")
    p.add_argument("--model",choices=("poll","default"),required=True);p.add_argument("--command",choices=WORDS,required=True)
    p.add_argument("--server-cpus",type=cpulist,required=True);p.add_argument("--client-cpus",type=cpulist,required=True)
    p.add_argument("--rounds",type=int,default=4);p.add_argument("--requests",type=int,default=3000000)
    p.add_argument("--io-diagnostic",action="store_true");a=p.parse_args()
    if platform.system()!="Linux" or not hasattr(os,"sched_getaffinity"):p.error("requires Linux with process accounting and CPU affinity")
    if a.server_cpus & a.client_cpus or not (a.server_cpus|a.client_cpus)<=os.sched_getaffinity(0):p.error("require disjoint available CPU sets")
    if not 1<=a.rounds<=16 or not 1<=a.requests<=30000000:p.error("unsupported measurement size")
    b=shutil.which(a.bench)
    if not b:p.error("redis-benchmark executable required")
    bench=Path(b).resolve(strict=True);bins={k:v.resolve(strict=True) for k,v in (("asm",a.asm),("llvm",a.llvm),("trial",a.trial)) if v}
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
    (out/"inputs.json").write_text(json.dumps({k:{"sha256":sha(v),"path":str(v)} for k,v in {**bins,"client":bench}.items()},indent=2)+"\n")
    order=TRIPLES if a.trial else PAIRS
    for i in range(a.rounds):
        for j,k in enumerate(order[i%len(order)],1):
            arm(a,bins[k],out/f"{i+1}-{k}",j,str(bench),a.server_cpus,a.client_cpus)
    print("PASS all nominal controls and client processes; no assertion on every timed payload.")

if __name__=="__main__":main()
