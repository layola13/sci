#!/usr/bin/env python3
"""Deterministic JSON corpus generator for task 52 (sa_std JSON bench).

Usage:  python3 gen_json_corpus.py <outdir>
Produces four corpora and a manifest with byte counts + sha256.
No network, no timestamp, no Python hash randomisation in the output:
every run with the same seed produces byte-identical files.
"""
import hashlib
import json
import os
import random
import sys

SEED = 52052


def _obj(rng, i):
    return {
        "id": i,
        "name": "user_%05d" % i,
        "active": (i % 3) != 0,
        "score": round((i % 10000) / 100.0, 2),
        "tags": ["alpha", "beta_%d" % (i % 7), "gamma"],
        "meta": {"k0": "v%d" % (i % 11), "k1": i % 97, "ok": (i % 2) == 0},
    }


def obj_array(rng, target):
    items = []
    i = 0
    total = 0
    while total < target:
        o = _obj(rng, i)
        items.append(o)
        i += 1
        if i % 256 == 0:
            total = len(json.dumps(items, separators=(",", ":"), ensure_ascii=False))
    return json.dumps(items, separators=(",", ":"), ensure_ascii=False).encode()


def deep(rng, target):
    # 12 levels of objects with a sibling array at each level.
    def level(depth, idx):
        if depth == 0:
            return {"leaf": idx, "text": "leaf_%d" % idx}
        return {
            "d%d" % depth: level(depth - 1, idx),
            "arr": [idx, idx + 1, idx + 2],
            "flag": (idx % 2) == 0,
        }
    items = [level(11, i) for i in range(2048)]
    data = json.dumps(items, separators=(",", ":"), ensure_ascii=False).encode()
    while len(data) < target:
        items.append(level(11, len(items)))
        data = json.dumps(items, separators=(",", ":"), ensure_ascii=False).encode()
    return data


def strings(rng, target):
    chunks = [
        "plain ascii text ",
        "quote:\" backslash:\\ ",
        "newline:\n tab:\t cr:\r ",
        "unicode:\u00e9 \u4f60\u597d \U0001f600 ",
        "control:\u0001 mixed \u007f ",
        "emoji:\U0001f600 literal bytes ",
    ]
    out = []
    total = 0
    i = 0
    while total < target:
        s = "".join(rng.choice(chunks) for _ in range(rng.randint(3, 8))) + str(i)
        out.append(s)
        total += len(s.encode("utf-8")) + 4
        i += 1
    return json.dumps(out, separators=(",", ":"), ensure_ascii=False).encode()


def emit(outdir, name, data, manifest):
    path = os.path.join(outdir, name)
    with open(path, "wb") as f:
        f.write(data)
    manifest.append({
        "name": name,
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    })


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: gen_json_corpus.py <outdir>")
    outdir = sys.argv[1]
    os.makedirs(outdir, exist_ok=True)
    rng = random.Random(SEED)
    manifest = []
    emit(outdir, "objarr_1m.json", obj_array(rng, 1_000_000), manifest)
    emit(outdir, "objarr_10m.json", obj_array(rng, 10_000_000), manifest)
    emit(outdir, "deep_1m.json", deep(rng, 1_000_000), manifest)
    emit(outdir, "strings_1m.json", strings(rng, 1_000_000), manifest)
    with open(os.path.join(outdir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump({"seed": SEED, "files": manifest}, f, indent=2, ensure_ascii=False)
        f.write("\n")
    for rec in manifest:
        print("%s %d %s" % (rec["name"], rec["bytes"], rec["sha256"]))


if __name__ == "__main__":
    main()
