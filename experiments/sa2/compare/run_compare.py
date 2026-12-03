#!/usr/bin/env python3
"""SA2 segment 23 -- one-click paired SLA vs SA2 line-count comparison.

Rebuilds every case with the current toolchain, checks both sides, runs both
sides, and regenerates COMPARE_TABLE.md.  No expander or syntax-surface change.

Usage:
    python3 experiments/sa2/compare/run_compare.py

Machine-leg environment (same caliber as earlier segments):
  * pinned  SA_STD_DIR = <repo>/sa_std
  * pinned  SLA_STD_DIR = /home/ctyun/sa_all/sla/sla_std
  * SLA_NO_FRESHNESS_CACHE=1, SA_PLUGIN_DEV=1
  * isolated plugin HOME at compare/.home (seeded from SLA_PLUGIN_SRC, default
    /home/ctyun/g16-home/.local/share/sa_plugins/installed/sla/current) so all
    six cache surfaces below are writable and can really be purged.
  * six cache surfaces purged before EVERY SLA compile:
      workdir/.sla-cache/expand
      workdir/.sla-cache/macros
      workdir/.sla-cache/imports
      workdir/.sla-cache/reachable
      workdir/.sla-cache/sab
      $HOME/.cache/sa/frontend
    (The freshness gate is additionally disabled by env; the host build cache
    workdir/.sa_cache is removed as well and --no-incremental is used.)

Artifacts per case (in this directory):
    <case>.sla        SLA author source
    <case>.sa2        SA2 author source (released sugar + raw-SA protocol)
    <case>.gen.sa     SA emitted by the real SLA toolchain
    <case>.expanded.sa SA emitted by the current SA2 expander

Counting rule: author lines = non-blank lines after dropping lines whose first
non-space characters are `//` (pure comment lines).  Generated/expanded SA use
the same rule.  Exit codes of both built binaries must match for a pair to be
valid; a case that fails to compile/expand/check/run is recorded as a gap.
"""

from __future__ import annotations

import os
import pathlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SA = ROOT / "zig-out/bin/sa"
EXPANDER_SRC = ROOT / "src/sa2/expand.zig"
HOME = HERE / ".home"
WORK = HERE / ".work"
TABLE = HERE / "COMPARE_TABLE.md"

SLA_PLUGIN_SRC = pathlib.Path(
    os.environ.get(
        "SLA_PLUGIN_SRC",
        "/home/ctyun/g16-home/.local/share/sa_plugins/installed/sla/current",
    )
)
SLA_STD_DIR = os.environ.get("SLA_STD_DIR", "/home/ctyun/sa_all/sla/sla_std")

CASES = [
    ("c01_arith", 13, "arith/const/let/multi-arg call/return reuse"),
    ("c02_branch_ternary", 15, "if-else/ternary/conditional value"),
    ("c03_for_sum", 15, "for loop/array sum/memory_addr"),
    ("c04_while_gcd", 6, "while loop/modulo/loop-carried state"),
    ("c05_struct_field", 7, "struct construction/field read+write"),
    ("c06_vec", 9, "Vec protocol/new+push+index/raw-SA calls"),
    ("c07_string", 5, "string literal/ptr+len/pass-to-function/raw-SA"),
    ("c08_early_return", 3, "nested control flow/early return/multi-exit"),
    ("c09_memaddr", 10, "memory_addr/stack_alloc/ptr_add/load"),
    ("c10_bitwise", 23, "bitwise and/shift combination"),
    ("c11_fib", 55, "recursion"),
    ("c12_result_tag", 21, "multi-function/tag branch/manual Result"),
]

CACHE_SUBS = ("expand", "macros", "imports", "reachable", "sab")


def run(cmd, *, cwd=None, env=None, timeout=300):
    """Run a command, capturing text with replacement for non-UTF8 bytes."""
    return subprocess.run(
        cmd, cwd=cwd, env=env, capture_output=True, text=True,
        errors="replace", timeout=timeout,
    )


def setup_home() -> bool:
    """Seed the isolated plugin HOME from the canonical install if needed."""
    so = HOME / ".local/share/sa_plugins/installed/sla/current/libsla.so"
    if so.exists():
        return True
    if not (SLA_PLUGIN_SRC / "libsla.so").exists():
        print(f"ERROR: SLA plugin source not found: {SLA_PLUGIN_SRC}", file=sys.stderr)
        return False
    dst = HOME / ".local/share/sa_plugins/installed/sla/current"
    dst.mkdir(parents=True, exist_ok=True)
    shutil.copytree(SLA_PLUGIN_SRC, dst, dirs_exist_ok=True)
    print(f"seeded plugin HOME at {HOME}")
    return True


def env_for_sla() -> dict:
    env = os.environ.copy()
    env.update({
        "HOME": str(HOME),
        "SA_PLUGIN_DEV": "1",
        "SLA_NO_FRESHNESS_CACHE": "1",
        "SA_STD_DIR": str(ROOT / "sa_std"),
        "SLA_STD_DIR": SLA_STD_DIR,
        "PATH": str(ROOT / "zig-out/bin") + os.pathsep + env.get("PATH", ""),
        "ZIG_GLOBAL_CACHE_DIR": str(WORK / "zig-global"),
        "ZIG_LOCAL_CACHE_DIR": str(WORK / "zig-local"),
    })
    return env


def clear_six_caches(wd: pathlib.Path, env: dict) -> None:
    for sub in CACHE_SUBS:
        shutil.rmtree(wd / ".sla-cache" / sub, ignore_errors=True)
    shutil.rmtree(pathlib.Path(env["HOME"]) / ".cache/sa/frontend", ignore_errors=True)
    shutil.rmtree(wd / ".sa_cache", ignore_errors=True)


def count_lines(path: pathlib.Path) -> int:
    if not path.exists():
        return 0
    n = 0
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        s = raw.strip()
        if not s or s.startswith("//"):
            continue
        n += 1
    return n


def compile_sla(name: str, env: dict) -> tuple[bool, pathlib.Path, str]:
    wd = WORK / name
    if wd.exists():
        shutil.rmtree(wd)
    wd.mkdir(parents=True)
    src = wd / (name + ".sla")
    shutil.copy(HERE / (name + ".sla"), src)
    clear_six_caches(wd, env)
    gen = wd / (name + ".gen.sa")
    r = run([str(SA), "sla", "build", name + ".sla", "--out", str(gen)],
            cwd=wd, env=env)
    log = r.stdout + "\n[stderr]\n" + r.stderr
    (wd / (name + ".sla.compile.log")).write_text(log, encoding="utf-8")
    ok = r.returncode == 0 and gen.exists()
    if ok:
        shutil.copy(gen, HERE / (name + ".gen.sa"))
    return ok, gen, log


def build_expander(env: dict) -> pathlib.Path | None:
    exp = WORK / "sa2expand"
    r = run(["zig", "build-exe", str(EXPANDER_SRC), "-femit-bin=" + str(exp)], env=env)
    if r.returncode != 0:
        print("expander build failed:", (r.stdout + r.stderr)[:1000], file=sys.stderr)
        return None
    return exp


def expand_sa2(name: str, exp: pathlib.Path, env: dict) -> tuple[bool, pathlib.Path, str]:
    wd = WORK / name
    wd.mkdir(parents=True, exist_ok=True)
    expanded = wd / (name + ".expanded.sa")
    r = run([str(exp), str(HERE / (name + ".sa2")), str(expanded)], cwd=wd, env=env)
    log = r.stdout + "\n[stderr]\n" + r.stderr
    (wd / (name + ".sa2.expand.log")).write_text(log, encoding="utf-8")
    ok = r.returncode == 0 and expanded.exists()
    if ok:
        shutil.copy(expanded, HERE / (name + ".expanded.sa"))
    return ok, expanded, log


def sa_check(path: pathlib.Path, env: dict) -> tuple[bool, str]:
    r = run([str(SA), "check", str(path), "--no-incremental"],
            cwd=path.parent, env=env)
    log = r.stdout + "\n[stderr]\n" + r.stderr
    (path.parent / (path.stem + ".check.log")).write_text(log, encoding="utf-8")
    return r.returncode == 0, log


def build_and_run(path: pathlib.Path, env: dict) -> tuple[int | None, str]:
    wd = path.parent
    binary = wd / (path.stem + ".bin")
    r = run([str(SA), "build", str(path), "-o", str(binary), "--no-incremental"],
            cwd=wd, env=env)
    if r.returncode != 0 or not binary.exists():
        return None, r.stdout + "\n[stderr]\n" + r.stderr
    rr = run([str(binary)], cwd=wd, env=env, timeout=60)
    return rr.returncode, rr.stdout + "\n[stderr]\n" + rr.stderr


def main() -> int:
    if not SA.exists():
        print(f"ERROR: sa binary missing: {SA}", file=sys.stderr)
        return 2
    if not setup_home():
        return 2
    WORK.mkdir(parents=True, exist_ok=True)
    env = env_for_sla()
    exp = build_expander(env)
    if exp is None:
        return 2

    rows = []
    all_ok = True
    for name, expected, tags in CASES:
        row = {"name": name, "expected": expected, "tags": tags}

        ok, gen, slog = compile_sla(name, env)
        row["sla_compile"] = ok
        row["sla_lines"] = count_lines(HERE / (name + ".sla"))
        row["gen_lines"] = count_lines(HERE / (name + ".gen.sa")) if ok else 0
        if not ok:
            row["gap"] = "SLA compile failed: " + slog.strip()[:300]

        ok2, expanded, elog = expand_sa2(name, exp, env)
        row["sa2_expand"] = ok2
        row["sa2_lines"] = count_lines(HERE / (name + ".sa2"))
        row["expanded_lines"] = count_lines(HERE / (name + ".expanded.sa")) if ok2 else 0
        if not ok2:
            row["gap"] = "SA2 expansion failed: " + elog.strip()[:300]

        checked = False
        if ok2:
            checked, clog = sa_check(expanded, env)
            if not checked:
                row["gap"] = "sa check failed: " + clog.strip()[:300]
        row["sa_check"] = checked

        sla_rc = sa_rc = None
        if ok:
            sla_rc, brlog = build_and_run(gen, env)
            if sla_rc is None:
                row["gap"] = "SLA build/run failed: " + brlog.strip()[:300]
        if checked:
            sa_rc, brlog = build_and_run(expanded, env)
            if sa_rc is None:
                row["gap"] = "SA2 build/run failed: " + brlog.strip()[:300]
        row["sla_rc"], row["sa_rc"] = sla_rc, sa_rc
        row["match"] = (
            ok and ok2 and checked and sla_rc is not None and sa_rc is not None
            and sla_rc == sa_rc and sla_rc == expected
        )
        if not row["match"] and "gap" not in row:
            row["gap"] = f"exit mismatch: sla={sla_rc} sa={sa_rc} expected={expected}"
        rows.append(row)
        all_ok = all_ok and row["match"]
        flag = "OK  " if row["match"] else "GAP "
        print(f"{flag}{name}: sla={row['sla_lines']} sa2={row['sa2_lines']} "
              f"gen={row['gen_lines']} exp={row['expanded_lines']} "
              f"rc={sla_rc}/{sa_rc}")

    total_sla = sum(r["sla_lines"] for r in rows)
    total_sa2 = sum(r["sa2_lines"] for r in rows)
    total_gen = sum(r["gen_lines"] for r in rows)
    total_exp = sum(r["expanded_lines"] for r in rows)

    lines = [
        "# SLA vs SA2 paired line counts (generated by run_compare.py)",
        "",
        "Author lines = non-blank, non-pure-comment lines; generated/expanded SA use the same rule.",
        "Exit code is the semantic proof: both sides must build, run and return the same number.",
        "",
        "| # | case | SLA author | SA2 author | SLA generated SA | SA2 expanded SA | SA2/SLA | gen/SLA | rc | syntax points |",
        "|---:|---|---:|---:|---:|---:|---:|---:|:---:|---|",
    ]
    for i, r in enumerate(rows, 1):
        ratio = f"{r['sa2_lines'] / r['sla_lines']:.2f}x" if r["sla_lines"] else "n/a"
        gratio = f"{r['gen_lines'] / r['sla_lines']:.2f}x" if r["sla_lines"] else "n/a"
        rc = f"{r['sla_rc']}/{r['sa_rc']}"
        lines.append(
            f"| {i} | `{r['name']}` | {r['sla_lines']} | {r['sa2_lines']} | "
            f"{r['gen_lines']} | {r['expanded_lines']} | {ratio} | {gratio} | {rc} | {r['tags']} |"
        )
    lines += [
        "| | **total** | **%d** | **%d** | **%d** | **%d** | **%.2fx** | **%.2fx** | | |"
        % (total_sla, total_sa2, total_gen, total_exp,
           total_sa2 / total_sla if total_sla else 0,
           total_gen / total_sla if total_sla else 0),
        "",
    ]
    gaps = [r for r in rows if not r["match"]]
    if gaps:
        lines += ["## Gaps", ""]
        for r in gaps:
            lines.append(f"- `{r['name']}`: {r.get('gap', 'unknown')}")
        lines.append("")
    TABLE.write_text("\n".join(lines), encoding="utf-8")
    print(f"\nwrote {TABLE.relative_to(ROOT)}")
    print(f"TOTAL sla={total_sla} sa2={total_sa2} gen={total_gen} expanded={total_exp} "
          f"sa2/sla={total_sa2 / total_sla if total_sla else 0:.2f}x")
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
