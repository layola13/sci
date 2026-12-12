#!/usr/bin/env python3
"""Build libsa_std_asm.a — the asm route's std archive — from this tree.

The asm driver's link set is: emitted .s + entry stub + embedded runtime
stub + this archive + -lc + libgcc. The archive has two layers, exactly
like experiments/asm_exp/link_model.py --prep:

  1. freestanding C runtime objects (experiments/asm_exp/sa_rtnet.c and
     sa_rtrest.c): the @extern runtime families the Zig runtime implements
     for the LLVM route (multipart, compress, chan select, ...). They are
     compiled -ffreestanding with no libc undefined symbols, so the fixed
     link shape never drags in crt/unwind objects.
  2. one object per sa_std/*.sa module, emitted with `sa build-asm --lib`
     (no _start) and assembled with `as --64`. @export labels are global
     in the emitted asm, so cross-module calls resolve at link time.

The native libsa_std.a is deliberately NOT used here: it is one
monolithic object that drags in ICU/compiler-rt and duplicates the
embedded runtime symbols (sa_mem_*, sa_env_*, sa_fmt_*, ...).

Usage (called by `zig build asm-std-archive`, or by hand):

  python3 scripts/prep_asm_std_archive.py --sa zig-out/bin/sa \
      --root . --out artifacts/sa_std_asm --jobs 8

The caller owns HOME / caches; this script only pins SA_STD_DIR to the
tree so the emitter resolves imports deterministically. Modules that
fail emit/assemble are skipped (counted and reported); cc/ar failures
are fatal. Objects are built in a per-run temp dir and only the final
archive + manifest are published into OUT (atomic replace), so a stale
object from an older tree — or a concurrent build — can never leak in.
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def run(cmd, env, cwd):
    return subprocess.run(cmd, cwd=cwd, env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sa", required=True, help="sa binary (emitter)")
    ap.add_argument("--root", required=True, help="repo root")
    ap.add_argument("--out", required=True, help="output directory")
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--cc", default="cc")
    ap.add_argument("--as", dest="as_bin", default="as")
    ap.add_argument("--ar", default="ar")
    args = ap.parse_args()

    root = Path(args.root).resolve()
    out = Path(args.out).resolve()
    sa = Path(args.sa).resolve()
    exp = root / "experiments" / "asm_exp"
    if not sa.is_file():
        raise SystemExit("sa binary not found: %s" % sa)
    out.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    # Objects live in a per-run temp dir (never in OUT): two concurrent
    # builds can never delete each other's objects, and a stale object
    # from an older tree can never leak in. Only the final archive and
    # manifest are published into OUT, atomically via os.replace.
    work = Path(tempfile.mkdtemp(prefix="prep-asm-std-", dir=str(out.parent)))
    try:
        return build_into(root, exp, sa, out, work, env, args)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def build_into(root, exp, sa, out, work, env, args):
    env = dict(env)
    env["SA_STD_DIR"] = str(root / "sa_std")
    env.pop("SA_PLUGIN_DEV", None)

    libs = []
    for c in ("sa_rtnet.c", "sa_rtrest.c"):
        o = work / (c[:-2] + ".o")
        p = run([args.cc, "-O2", "-fno-stack-protector", "-ffreestanding",
                 "-c", str(exp / c), "-o", str(o)], env, root)
        if p.returncode != 0:
            raise SystemExit("compile %s: %s" % (c, p.stderr.decode()[:500]))
        libs.append(o)

    hosted_libs = []
    files = sorted((root / "sa_std").rglob("*.sa"))

    # The textual asm emitter does not flatten @import layout declarations.
    # Use the checked-in standard library's numeric size definitions for
    # its own hosted module objects, never a guessed width. Local #def wins.
    sizes = {}
    for header in sorted((root / "sa_std").rglob("*.sal")):
        for name, value in re.findall(r"^\s*#def\s+(\w+_SIZE)\s*=\s*(\d+)\b",
                                      header.read_text(), re.MULTILINE):
            sizes.setdefault(name, set()).add(int(value))

    def build_one(f):
        stem = str(f.relative_to(root)).replace("/", "__")[:-3]
        s_out = work / ("lib_" + stem + ".s")
        o_out = work / ("lib_" + stem + ".o")
        e = run([str(sa), "build-asm", str(f), "--lib", "-o", str(s_out)],
                env, root)
        if e.returncode != 0:
            return (f, "emit rc=%d: %s" % (e.returncode,
                                           e.stderr.decode()[:200]))
        a = run([args.as_bin, "--64", "-o", str(o_out), str(s_out)],
                env, root)
        if a.returncode != 0:
            return (f, "as rc=%d: %s" % (a.returncode,
                                         a.stderr.decode()[:200]))
        # A hosted module must use the same allocator as its executable.
        # Mixing a freestanding bump pointer with native free/realloc is invalid.
        hs, ho = work / ("host_" + stem + ".s"), work / ("host_" + stem + ".o")
        text = f.read_text()
        local = set(re.findall(r"^\s*#def\s+(\w+_SIZE)\s*=", text, re.MULTILINE))
        # Sizes used inside imported [MACRO] bodies count too: once
        # EXPAND lines actually expand (muse 49029), MUTEX_NEW in
        # mpsc_list.sa allocates Mutex_SIZE, which never appears in
        # the module text itself. Scan the transitive import closure.
        seen, stack, closure = set(), [f.resolve()], []
        while stack:
            cur = stack.pop()
            if cur in seen:
                continue
            seen.add(cur)
            try:
                cur_text = cur.read_text()
            except OSError:
                continue
            closure.append(cur_text)
            for imp in re.findall(r'@import\s+"([^"]+)"', cur_text):
                cand = Path(imp) if os.path.isabs(imp) else cur.parent / imp
                if not cand.is_file():
                    cand2 = root / "sa_std" / imp
                    if cand2.is_file():
                        cand = cand2
                if cand.is_file():
                    stack.append(cand.resolve())
        used = set(re.findall(r"\b(?:stack_)?alloc\s+(\w+_SIZE)\b",
                              "\n".join(closure)))
        prelude = []
        for name in sorted((used - local) & sizes.keys()):
            if len(sizes[name]) != 1:
                raise ValueError("conflicting std layout size " + name)
            prelude.append("#def %s = %d" % (name, next(iter(sizes[name]))))
        if prelude:
            source = work / ("host_" + stem + ".sa")
            # The copy lives in the per-run temp dir, so relative
            # @import paths would resolve against the temp dir and
            # break: imported [MACRO] definitions (e.g.
            # DEFAULT_HASHER_WRITE_STR via hash.sa) vanished, and the
            # emitter silently skipped the EXPAND lines until muse
            # 49029 made that a named UnknownExpand error. Rewrite
            # this module's own imports to absolute paths; nested
            # imports resolve relative to their own files as usual.
            def absolutize(m):
                imp = m.group(1)
                if os.path.isabs(imp):
                    return m.group(0)
                return '@import "%s"' % (f.parent / imp).resolve()

            text = re.sub(r'@import\s+"([^"]+)"', absolutize, text)
            source.write_text("\n".join(prelude) + "\n" + text)
        else:
            source = f
        e = run([str(sa), "build-asm", str(source), "--lib", "--asm-hosted-module",
                 "-o", str(hs)], env, root)
        if e.returncode != 0:
            raise RuntimeError("hosted emit %s: %s" % (f, e.stderr.decode()[:400]))
        a = run([args.as_bin, "--64", "-o", str(ho), str(hs)], env, root)
        if a.returncode != 0:
            raise RuntimeError("hosted assemble %s: %s" % (f, a.stderr.decode()[:400]))
        return (f, (o_out, ho))

    skipped = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        for f, res in ex.map(build_one, files):
            if isinstance(res, tuple):
                libs.append(res[0])
                hosted_libs.append(res[1])
            else:
                skipped.append((f, res))
    tmp_arc = work / "libsa_std_asm.a"
    ar = run([args.ar, "rcs", str(tmp_arc)] +
             [str(p) for p in libs], env, root)
    if ar.returncode != 0:
        raise SystemExit("ar failed: " + ar.stderr.decode()[:500])
    # Hosted executables get their entire handle registry and host ABI from
    # the native sa_std runtime. Never mix the freestanding host providers
    # into that link: similarly named handles are not interchangeable.
    hosted = work / "libsa_std_asm_modules.a"
    hr = run([args.ar, "rcs", str(hosted)] +
             [str(p) for p in hosted_libs], env, root)
    if hr.returncode != 0:
        raise SystemExit("module archive failed: " + hr.stderr.decode()[:500])
    os.replace(hosted, out / hosted.name)
    sha = hashlib.sha256(tmp_arc.read_bytes()).hexdigest()
    tmp_manifest = work / "std_objects.json"
    tmp_manifest.write_text(
        json.dumps([str(p) for p in libs], indent=1) + "\n")
    os.replace(tmp_arc, out / "libsa_std_asm.a")
    os.replace(tmp_manifest, out / "std_objects.json")
    arc = out / "libsa_std_asm.a"
    print("prep: %d objects (%d sa_std modules skipped) -> %s (%d bytes, sha256 %s)"
          % (len(libs), len(skipped), arc, arc.stat().st_size, sha[:16]))
    for f, why in skipped[:10]:
        print("  skipped %s: %s" % (f.relative_to(root), why))
    return 0


if __name__ == "__main__":
    sys.exit(main())
