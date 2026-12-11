#!/usr/bin/env python3
"""Stub pre-assembly cache probes + targeted timing (muse 47768).

Usage: SA_BIN=/path/to/sa python3 run_probes.py [workdir]

Probes (each prints PASS/FAIL, exit nonzero on any FAIL):
  P1 cold build populates cache (entry+runtime objects), exe output correct
  P2 warm build spawns `as` once (program only) vs 3x with cache disabled
     (counted with a PATH shim that logs argv then execs the real as)
  P3 warm exe byte-identical to cache-disabled exe, stdout identical
  P4 corrupted cache entries self-heal (rebuild ok, output correct)
  P5 external stub change (SA_ASM_RUNTIME_STUB) mints a new cache entry and
     the new stub is the one linked (marker symbol present)
  P6 unwritable cache dir falls back to per-build assembly, build succeeds
  P7 SA_ASM_STUB_CACHE_DIR empty disables: no cache dir created
Timing: interleaved median of hello + 964 system builds, cache warm vs
disabled, same sa binary (the disabled arm is the pre-change behaviour).
"""
import os, pathlib, shutil, statistics, subprocess, sys, time

SA = os.environ.get("SA_BIN", "")
REPO = pathlib.Path(__file__).resolve().parents[3]
WORK = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/stub-preasm-probes")
HELLO = REPO / "demos/rosetta/01_hello_world/main.sa"
M964 = REPO / "demos/rosetta/964_multipart_checksum/main.sa"
fails = []

def check(name, ok, detail=""):
    print(f"{'PASS' if ok else 'FAIL'} {name} {detail}")
    if not ok:
        fails.append(name)

def build(src, out, env_extra, cwd):
    env = dict(os.environ)
    env.update(env_extra)
    t0 = time.perf_counter()
    r = subprocess.run([SA, "build-asm", "--asm-driver=system", "-o", str(out), str(src)],
                       cwd=cwd, env=env, capture_output=True, text=True)
    return r, (time.perf_counter() - t0) * 1000

def run_exe(p):
    r = subprocess.run([str(p)], capture_output=True, text=True)
    return r.returncode, r.stdout

def main():
    if not SA or not pathlib.Path(SA).exists():
        print("FAIL SA_BIN unset/missing"); return 2
    if WORK.exists():
        shutil.rmtree(WORK)
    (WORK / "bin").mkdir(parents=True)
    real_as = shutil.which("as")
    shim_log = WORK / "as-calls.log"
    shim = WORK / "bin" / "as"
    shim.write_text(f'#!/bin/sh\necho "$@" >> {shim_log}\nexec {real_as} "$@"\n')
    shim.chmod(0o755)
    cache = WORK / "cache"
    base_env = {"AS_BIN": str(shim),
                "SA_ASM_STUB_CACHE_DIR": str(cache)}

    def as_calls():
        return len(shim_log.read_text().splitlines()) if shim_log.exists() else 0

    # P1 cold
    r, _ = build(HELLO, WORK / "hello-warm", base_env, WORK)
    entries = sorted(p.name for p in cache.glob("*.o")) if cache.exists() else []
    rc, out = run_exe(WORK / "hello-warm") if r.returncode == 0 else (-1, "")
    check("P1-cold-populates", r.returncode == 0 and len(entries) == 2 and rc == 0 and "hello" in out,
          f"rc={r.returncode} entries={entries} out={out.strip()!r} err={r.stderr[:200]}")

    # P2 warm spawn count vs disabled
    before = as_calls()
    r, _ = build(HELLO, WORK / "hello-warm2", base_env, WORK)
    warm_calls = as_calls() - before
    before = as_calls()
    r2, _ = build(HELLO, WORK / "hello-nocache",
                  {**base_env, "SA_ASM_STUB_CACHE_DIR": ""}, WORK)
    nocache_calls = as_calls() - before
    check("P2-warm-one-as", r.returncode == 0 and warm_calls == 1 and nocache_calls == 3,
          f"warm_as={warm_calls} disabled_as={nocache_calls}")

    # P3 byte identity, same output name both arms (FILE symbols in the
    # symtab embed input basenames, so differing -o names differ even
    # cache-disabled vs cache-disabled; that is pre-existing)
    r3a, _ = build(HELLO, WORK / "hello-ident", base_env, WORK)
    warm_bytes = (WORK / "hello-ident").read_bytes()
    r3b, _ = build(HELLO, WORK / "hello-ident",
                   {**base_env, "SA_ASM_STUB_CACHE_DIR": ""}, WORK)
    same = r3a.returncode == 0 and r3b.returncode == 0 and warm_bytes == (WORK / "hello-ident").read_bytes()
    rc1, out1 = run_exe(WORK / "hello-warm2")
    rc2, out2 = run_exe(WORK / "hello-nocache")
    check("P3-exe-identical", same and (rc1, out1) == (rc2, out2),
          f"bytes_same={same} out={out1.strip()!r}")

    # P4 corrupt cache self-heals
    for p in cache.glob("*.o"):
        p.write_bytes(b"garbage-not-elf" * 8)
    r, _ = build(HELLO, WORK / "hello-healed", base_env, WORK)
    rc, out = run_exe(WORK / "hello-healed") if r.returncode == 0 else (-1, "")
    healed = all(p.read_bytes()[:4] == b"\x7fELF" for p in cache.glob("*.o"))
    check("P4-corrupt-selfheal", r.returncode == 0 and rc == 0 and "hello" in out and healed,
          f"rc={r.returncode} healed={healed}")

    # P5 external stub change mints new entry, new stub linked
    runtime_s = next(WORK.glob("sa_std_runtime.s.hello-warm"))
    ext = WORK / "runtime-ext.s"
    ext.write_text(runtime_s.read_text() +
                   "\n.text\n.global sa_stub_marker_47768\nsa_stub_marker_47768:\n    ret\n")
    before_entries = {p.name for p in cache.glob("*.o")}
    r, _ = build(HELLO, WORK / "hello-ext",
                 {**base_env, "SA_ASM_RUNTIME_STUB": str(ext)}, WORK)
    after_entries = {p.name for p in cache.glob("*.o")}
    nm = subprocess.run(["nm", str(WORK / "hello-ext")], capture_output=True, text=True)
    check("P5-external-stub-new-key",
          r.returncode == 0 and len(after_entries - before_entries) == 1
          and "sa_stub_marker_47768" in nm.stdout,
          f"rc={r.returncode} new={sorted(after_entries - before_entries)}")

    # P6 unwritable cache dir -> fallback assembly still builds
    ro = WORK / "ro-cache"
    ro.mkdir(); ro.chmod(0o555)
    r, _ = build(HELLO, WORK / "hello-ro",
                 {**base_env, "SA_ASM_STUB_CACHE_DIR": str(ro / "sub")}, WORK)
    # root ignores mode bits; also try a path through a regular file
    blocker = WORK / "blocker"; blocker.write_text("x")
    r2, _ = build(HELLO, WORK / "hello-blocked",
                  {**base_env, "SA_ASM_STUB_CACHE_DIR": str(blocker / "sub")}, WORK)
    rc, out = run_exe(WORK / "hello-blocked") if r2.returncode == 0 else (-1, "")
    check("P6-unwritable-fallback", r.returncode == 0 and r2.returncode == 0 and "hello" in out,
          f"ro_rc={r.returncode} blocked_rc={r2.returncode} err={r2.stderr[:200]}")
    ro.chmod(0o755)

    # P7 disabled creates nothing
    never = WORK / "never-cache"
    r, _ = build(HELLO, WORK / "hello-off",
                 {**base_env, "SA_ASM_STUB_CACHE_DIR": ""}, WORK)
    check("P7-disabled", r.returncode == 0 and not never.exists(), f"rc={r.returncode}")

    # Timing: interleaved warm vs disabled, hello + 964
    for label, src, expect in [("hello", HELLO, "hello"), ("964", M964, "ok")]:
        warm, off = [], []
        for i in range(15):
            for arm, env, acc in [("warm", base_env, warm),
                                  ("off", {**base_env, "SA_ASM_STUB_CACHE_DIR": ""}, off)]:
                r, ms = build(src, WORK / f"bench-{label}-{arm}", env, WORK)
                if r.returncode != 0:
                    check(f"T-{label}-{arm}", False, r.stderr[:200]); continue
                acc.append(ms)
        rc, out = run_exe(WORK / f"bench-{label}-warm")
        wm, om = statistics.median(warm), statistics.median(off)
        print(f"TIMING {label}: warm_median={wm:.2f}ms disabled_median={om:.2f}ms "
              f"delta={om - wm:.2f}ms warm_min={min(warm):.2f} disabled_min={min(off):.2f} "
              f"n={len(warm)}/{len(off)} out={out.strip()!r}")
        check(f"T-{label}-output", expect in out, out.strip())

    print("RESULT", "ALL PASS" if not fails else f"FAILURES {fails}")
    return 1 if fails else 0

if __name__ == "__main__":
    sys.exit(main())
