#!/usr/bin/env python3
"""SA2 segment 26 -- paired line-count re-measurement (pure measurement).

Same 12-pair corpus as segment 23.  The SLA side reuses the committed
``*.gen.sa`` artifacts (no ``.sla`` source changed since SEG23, so no fresh
SLA recompile -- keeps the job light while the box has a heavy dr4 baseline
running).  The SA2 side is expanded freshly with the current expander from
``src/sa2/expand.zig`` (v6, unchanged by this segment), using each case's
minimal released-sugar form: c05 -> c05_struct_field.sugar.sa2 (SEG24
struct sugar), c07 -> c07_string.sugar.sa2 (SEG25 string sugar), all other
cases -> the SEG23 ``*.sa2`` which already used every sugar released up to
SEG23 (control flow, auto-!, expression layer, memory_addr, let, const).

Both sides are ``sa check``ed, built and run; exit codes must match.  Line
counts use the exact SEG23 rule (non-blank, non-pure-comment).  The output
table adds the SEG23 baseline side by side and a per-cell delta.

Usage:
    python3 experiments/sa2/compare/run_compare_seg26.py
"""

from __future__ import annotations

import pathlib
import shutil
import sys

import run_compare as C

HERE = pathlib.Path(__file__).resolve().parent
WORK = HERE / ".work" / "seg26"
TABLE = HERE / "COMPARE_TABLE_SEG26.md"
BASE_TABLE = HERE / "COMPARE_TABLE.md"

# SEG24/SEG25 sugar rewrites are the only cells whose minimal form changed
# after SEG23.  Every other cell was already minimal under the sugar released
# by SEG23 (see RESULT-SA2-SEG26.md §2 for the per-cell justification).
SUGAR_SRC = {
    "c05_struct_field": "c05_struct_field.sugar.sa2",
    "c07_string": "c07_string.sugar.sa2",
}


def read_baseline():
    """Parse SEG23's committed COMPARE_TABLE.md into {name: row dict}."""
    rows = {}
    for line in BASE_TABLE.read_text(encoding="utf-8").splitlines():
        if not line.startswith("| ") or "`c" not in line:
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 8:
            continue
        name = cells[1].strip("`")
        rows[name] = {
            "sla": int(cells[2]),
            "sa2": int(cells[3]),
            "gen": int(cells[4]),
            "expanded": int(cells[5]),
            "ratio": cells[6],
            "rc": cells[8],
        }
    return rows


def main() -> int:
    if not C.SA.exists():
        print(f"ERROR: sa binary missing: {C.SA}", file=sys.stderr)
        return 2
    if not C.setup_home():
        return 2
    WORK.mkdir(parents=True, exist_ok=True)
    env = C.env_for_sla()
    exp = C.build_expander(env)
    if exp is None:
        return 2

    baseline = read_baseline()
    rows = []
    all_ok = True
    for name, expected, tags in C.CASES:
        wd = WORK / name
        if wd.exists():
            shutil.rmtree(wd)
        wd.mkdir(parents=True)

        src_name = SUGAR_SRC.get(name, name + ".sa2")
        src = HERE / src_name
        expanded = wd / (name + ".expanded.sa")

        # Fresh expansion with the current (unmodified) expander.
        r = C.run([str(exp), str(src), str(expanded)], cwd=wd, env=env)
        expand_ok = r.returncode == 0 and expanded.exists()
        (wd / (name + ".expand.log")).write_text(
            r.stdout + "\n[stderr]\n" + r.stderr, encoding="utf-8")

        # SA2 side: check + build + run in the scratch dir.
        sa_rc = None
        checked = False
        if expand_ok:
            checked, clog = C.sa_check(expanded, env)
            if checked:
                sa_rc, brlog = C.build_and_run(expanded, env)
        else:
            clog = "expansion failed"
            brlog = ""

        # SLA side: reuse committed .gen.sa (SLA source unchanged since SEG23).
        gen_src = HERE / (name + ".gen.sa")
        gen = wd / (name + ".gen.sa")
        shutil.copy(gen_src, gen)
        sla_rc, sbrlog = C.build_and_run(gen, env)

        row = {
            "name": name,
            "src_name": src_name,
            "sla": C.count_lines(HERE / (name + ".sla")),
            "sa2": C.count_lines(src),
            "expanded": C.count_lines(expanded) if expand_ok else 0,
            "gen": C.count_lines(gen_src),
            "checked": checked,
            "sla_rc": sla_rc,
            "sa_rc": sa_rc,
            "rc": f"{sla_rc}/{sa_rc}",
            "tags": tags,
            "match": bool(checked and sla_rc is not None and sa_rc is not None
                          and sla_rc == sa_rc == expected),
            "expand_ok": expand_ok,
            "expand_log": (r.stdout + r.stderr).strip()[:300],
            "check_log": clog.strip()[:300] if isinstance(clog, str) else "",
            "build_log": brlog.strip()[:300] if isinstance(brlog, str) else "",
        }
        base = baseline.get(name, {})
        row["base"] = base
        rows.append(row)
        all_ok = all_ok and row["match"]
        flag = "OK  " if row["match"] else "GAP "
        print(f"{flag}{name}: src={src_name} sla={row['sla']} sa2={row['sa2']} "
              f"exp={row['expanded']} rc={row['rc']} "
              f"(SEG23 sa2={base.get('sa2')}, exp={base.get('expanded')})")

    total_sla = sum(r["sla"] for r in rows)
    total_sa2 = sum(r["sa2"] for r in rows)
    total_exp = sum(r["expanded"] for r in rows)
    b_sla = sum(r["base"].get("sla", 0) for r in rows)
    b_sa2 = sum(r["base"].get("sa2", 0) for r in rows)
    b_exp = sum(r["base"].get("expanded", 0) for r in rows)

    lines = [
        "# SLA vs SA2 paired line counts -- SEG26 re-measurement",
        "",
        "Generated by `run_compare_seg26.py`. Counting rule is identical to SEG23:",
        "author lines = non-blank, non-pure-comment lines; exit codes must match.",
        "SLA `.gen.sa` reuses the SEG23 committed artifact (`.sla` unchanged);",
        "SA2 is freshly expanded with the current v6 expander; c05/c07 use the",
        "SEG24/SEG25 sugar rewrites, all other cells are the SEG23 minimal forms.",
        "",
        "| # | case | SA2 source | SLA author | SA2 author (SEG26) | SA2 author (SEG23) | delta author | SA2 expanded SA (SEG26) | SA2 expanded SA (SEG23) | SA2/SLA (SEG26) | SA2/SLA (SEG23) | rc |",
        "|---:|---|---|---:|---:|---:|---:|---:|---:|---:|---:|:---:|",
    ]
    for i, r in enumerate(rows, 1):
        b = r["base"]
        d = r["sa2"] - b.get("sa2", 0)
        dstr = f"{d:+d}" if d else "0"
        ratio = f"{r['sa2'] / r['sla']:.2f}x" if r["sla"] else "n/a"
        lines.append(
            f"| {i} | `{r['name']}` | `{r['src_name']}` | {r['sla']} | "
            f"{r['sa2']} | {b.get('sa2', '-')} | {dstr} | {r['expanded']} | "
            f"{b.get('expanded', '-')} | {ratio} | {b.get('ratio', '-')} | {r['rc']} |"
        )
    ratio26 = f"{total_sa2 / total_sla:.2f}x" if total_sla else "n/a"
    ratio23 = f"{b_sa2 / b_sla:.2f}x" if b_sla else "n/a"
    lines += [
        f"| | **total** | | **{total_sla}** | **{total_sa2}** | **{b_sa2}** | "
        f"**{total_sa2 - b_sa2:+d}** | **{total_exp}** | **{b_exp}** | "
        f"**{ratio26}** | **{ratio23}** | |",
        "",
    ]
    gaps = [r for r in rows if not r["match"]]
    if gaps:
        lines += ["## Gaps", ""]
        for r in gaps:
            lines.append(
                f"- `{r['name']}`: expand_ok={r['expand_ok']} check={r['checked']} "
                f"rc={r['rc']} expand={r['expand_log']!r} "
                f"check={r['check_log']!r} build={r['build_log']!r}")
        lines.append("")
    TABLE.write_text("\n".join(lines), encoding="utf-8")
    print(f"\nwrote {TABLE.relative_to(HERE.parents[1])}")
    print(f"TOTAL sla={total_sla} sa2={total_sa2} (SEG23 {b_sa2}) "
          f"expanded={total_exp} (SEG23 {b_exp}) "
          f"sa2/sla={ratio26} (SEG23 {ratio23})")
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
