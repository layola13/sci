#!/usr/bin/env python3
"""Probe: every raw-SQL entry in sa_std/db must carry a header
comment marking it fixed SQL/DDL only and pointing untrusted
values at the prepare/bind path (muse #48225).

Run from the repo root: python3 sa_std/db/probes/raw_sql_header_probe.py
Exit 0 iff all entries pass.
"""
import pathlib
import sys

ENTRIES = [
    ("sa_std/db/core/postgres.sai", "@extern sa_pg_exec(", "sa_pg_prepare"),
    ("sa_std/db/core/mysql_client.sai", "@extern sa_mysql_query", "sa_mysql_prepare"),
    ("sa_std/db/storage/plugin_sqlite.sa", "[MACRO] SA_SQLITE_EXEC", "SA_SQLITE_PREPARE"),
    ("sa_std/db/storage/plugin_sqlite.sa", "[MACRO] SA_SQLITE_QUERY_JSON", "SA_SQLITE_PREPARE"),
]
REQUIRED = ["RAW SQL entry", "fixed SQL/DDL only", "untrusted",
            "no escaping helper", "SQL injection"]

def header_block(lines, idx):
    block = []
    i = idx - 1
    while i >= 0 and lines[i].lstrip().startswith("//"):
        block.append(lines[i])
        i -= 1
    return "\n".join(reversed(block))

def main():
    root = pathlib.Path(__file__).resolve().parents[3]
    failures = 0
    for rel, marker, bind_ref in ENTRIES:
        lines = (root / rel).read_text().splitlines()
        hits = [i for i, ln in enumerate(lines) if ln.startswith(marker)]
        if len(hits) != 1:
            print(f"FAIL {rel} {marker}: found {len(hits)} definitions")
            failures += 1
            continue
        block = header_block(lines, hits[0])
        missing = [p for p in REQUIRED + [bind_ref] if p not in block]
        if missing:
            print(f"FAIL {rel}:{hits[0]+1} {marker}: header missing {missing}")
            failures += 1
        else:
            print(f"PASS {rel}:{hits[0]+1} {marker}: raw-SQL header present")
    print(f"raw_sql_header_probe: {len(ENTRIES)-failures}/{len(ENTRIES)} PASS")
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(main())
