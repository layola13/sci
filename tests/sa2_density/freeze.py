"""Explicitly regenerate only when voting a new corpus baseline, never during tests."""
import hashlib, json, subprocess, sys
from pathlib import Path
from metrics import measure

here=Path(__file__).resolve().parent; root=here.parents[1]
base="e0b50865d338f9746bf89fe7f1fc403741eddf03"
def git(*args,binary=False):
    out=subprocess.check_output(["git","-C",root,*args]); return out if binary else out.decode()
def frozen(path): return git("show",base+":"+path,binary=True)
a={"barrier":"sync/barrier","growvec":"alloc/growvec","mock_io":"testing/mock_io","mpsc_list":"sync/mpsc_list",
   "mutex":"sync/mutex/mutex","once":"sync/once","raw":"core/memory/raw","sort":"core/slice/sort"}
b={"mpsc":"sync/mpsc","linked_list":"collections/linked_list","hashset":"collections/hashset/hashset",
   "vec":"alloc/vec","btree_set":"collections/btree/btree_set","hashmap":"collections/hashmap/hashmap",
   "btree_map":"collections/btree/btree_map","binary_heap":"collections/heap/binary_heap","vec_deque":"collections/deque/vec_deque"}
pairs=[]
for group,loc in (("harden1",a),("harden2",b)):
    paths=git("ls-tree","-r","--name-only",base,"experiments/sa2/"+group).splitlines()
    for p in sorted(x for x in paths if x.endswith(".sa2")):
        pairs.append((group,"sa_std/"+loc[Path(p).stem]+".sa",p))
paths=git("ls-tree","-r","--name-only",base,"experiments/asm_exp/programs").splitlines()
import re
for p in sorted(x for x in paths if re.search(r"/p[1-5]_[^/]+\.sa$",x)):
    pairs.append(("compiler-p1-p5",p,p))
rows=[]
for family,hand,surface in pairs:
    def record(path):
        raw=frozen(path)
        return {"path":path,"sha256":hashlib.sha256(raw).hexdigest(),**measure(raw.decode())}
    rows.append({"family":family,"hand":record(hand),"surface":record(surface)})
legacy=[p for p in git("ls-tree","-r","--name-only",base).splitlines() if p.endswith(".sa2")]
(here/"manifest.json").write_text(json.dumps({"base":base,"selection":"all harden1/2 whole-library rewrites; all compiler p1-p5 originals as initial surface","rows":rows,"legacy":legacy},indent=2)+"\n")
print(len(rows),"density rows;",len(legacy),"legacy inputs")
