"""Run only ordinary policy/unsupported-transport checks; no DB server required."""
import argparse
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

def main():
    p = argparse.ArgumentParser()
    p.add_argument("library", type=Path)
    p.add_argument("--child", action="store_true")
    a = p.parse_args()
    lib = a.library.resolve(strict=True)
    if not a.child:
        env = {k: v for k,v in os.environ.items() if not k.startswith("SA_POLICY_") and k != "SA_AUDIT_FILE"}
        env["SA_POLICY_JSON"] = '{"permissions":{"net":{"mode":"deny"}}}'
        q = subprocess.run([sys.executable, str(Path(__file__).resolve()), str(lib), "--child"],
                           env=env, stdout=subprocess.PIPE, text=True, check=True, timeout=12)
        print(q.stdout, end="")
        return
    if not __debug__: raise SystemExit("assertions must be enabled")
    u32, u64, buf = C.c_uint32, C.c_uint64, C.c_char_p
    std = C.CDLL(str(lib))
    prefix = [buf,u64,u32,buf,u64,buf,u64,buf,u64]
    def function(name, suffix):
        f = getattr(std,name)
        f.argtypes = prefix + suffix + [C.POINTER(u64)]
        f.restype = C.c_int32
        return f
    pg = function("sa_pg_connect",[u32,u32])
    my = function("sa_mysql_connect",[])
    my_option = function("sa_mysql_connect_with_transport",[u32])
    def args(port):
        return [b"127.0.0.1",9,port,b"orders",6,None,0,b"business",8]
    rows = []
    for name,fn,port,opts,want in (
        ("pg-denied",pg,5432,[1000,0],10),
        ("mysql-denied",my,3306,[],-105),
        ("mysql-explicit-tcp-denied",my_option,3306,[0],-105),
        ("pg-secure-unsupported",pg,5432,[1000,1],8),
        ("mysql-secure-unsupported",my_option,3306,[1],-106)):
        handle=u64(99)
        got=fn(*args(port),*opts,C.byref(handle))
        assert (got,handle.value)==(want,0),(name,got,handle.value)
        rows.append([name,got,handle.value])
    print(json.dumps({"rows":rows,"libsha256":hashlib.sha256(lib.read_bytes()).hexdigest(),
                      "positive_live_database_test":False},sort_keys=True))
if __name__=="__main__":
    main()
