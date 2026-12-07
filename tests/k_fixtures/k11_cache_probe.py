#!/usr/bin/env python3
"""SEG-98 K11 fixture: std-tree cache fingerprint collision precondition.

The std-tree digest memo (src/cli/source_tree.zig:277-286) compares only
(path, size, mtime) for every file in the tree; content is never hashed in the
comparison. This fixture (a) verifies that structural fact against the pinned
source and (b) demonstrates the collision on two real files with different
bytes but identical size and mtime. It does not attempt to drive a stale build
end-to-end: that would require a deterministic post-hoc std edit plus a build
cache seam, which this segment cannot add without changing build.zig.
"""
import os, pathlib, re, sys, tempfile

TREE = pathlib.Path('/media/vdb/cb-seg98-work/sci')
SRC = TREE / 'src/cli/source_tree.zig'
text = SRC.read_text()
m = re.search(r'pub fn stdTreeFileListsEqual.*?\n}\n', text, re.S)
assert m, 'stdTreeFileListsEqual not found'
body = m.group(0)
checks = {
    'path': bool(re.search(r'eql\(u8,\s*a\.path,\s*b\.path\)', body)),
    'size': bool(re.search(r'a\.size\s*!=\s*b\.size', body)),
    'mtime': bool(re.search(r'a\.mtime\.toNanoseconds\(\)\s*!=\s*b\.mtime\.toNanoseconds\(\)', body)),
}
compared = {f for f, ok in checks.items() if ok}
print('compared fields:', sorted(compared))
if compared != {'path', 'size', 'mtime'} or re.search(r'hash|digest|content', body):
    print('UNEXPECTED: fingerprint comparison changed; re-check K11')
    sys.exit(2)
print('K11 STRUCTURAL: content is absent from the std-tree memo comparison')

with tempfile.TemporaryDirectory(dir='/media/vdb') as d:
    a = pathlib.Path(d) / 'a.sa'
    b = pathlib.Path(d) / 'b.sa'
    a.write_text('return 11\n')
    b.write_text('return 99\n')  # same length, different bytes
    st = os.stat(a)
    os.utime(b, ns=(st.st_atime_ns, st.st_mtime_ns))
    sb = os.stat(b)
    same = (st.st_size == sb.st_size and st.st_mtime_ns == sb.st_mtime_ns)
    print('same size:', st.st_size == sb.st_size, 'same mtime_ns:', st.st_mtime_ns == sb.st_mtime_ns)
    print('different content:', a.read_bytes() != b.read_bytes())
    if not same:
        print('COLLISION NOT ESTABLISHED')
        sys.exit(3)
print('K11 COLLISION PRECONDITION: CONFIRMED')
