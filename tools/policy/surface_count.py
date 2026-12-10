#!/usr/bin/env python3
"""Inventory the size of the declared ABI, not authorization coverage.

Counts unique public Zig function names, not stubs, aliases, vtables, plugins
or transitive acquisitions. A group count is not a statement of protection.
"""
import json,re
from pathlib import Path
root=Path(__file__).resolve().parents[2]/'src/runtime'
export=re.compile(r'(?m)^pub export fn\s+(sa_(?:std_)?(?:fs|net|dl)_[A-Za-z0-9_]+)\(')
groups={}
for p in sorted(root.rglob('*.zig')):
 if p.name.startswith('test') or any(x.startswith('test') for x in p.relative_to(root).parts):continue
 target='windows' if 'sa_std_windows' in str(p.relative_to(root)) else 'other-runtime-source'
 for name in export.findall(p.read_text()):
  kind=re.match(r'sa_(?:std_)?(fs|net|dl)_',name)[1]
  groups.setdefault(target,{}).setdefault(kind,set()).add(name)
print(json.dumps({k:{c:len(v) for c,v in sorted(g.items())} for k,g in sorted(groups.items())},indent=2))
