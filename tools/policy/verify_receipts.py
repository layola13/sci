#!/usr/bin/env python3
"""Verify actual named passes; a zero-exit filtered or empty suite is not proof."""
import argparse
from collections import Counter
from pathlib import Path
import re
from ambient_cases import LAUNCH, MUTATORS, MODES, SATELLITE

POLICY_TESTS = {
    "policy tokens json: parse, mint, consume once", "policy tokens json: strict shape",
    "policy: absent categories default to deny",
    "policy: design-draft config parses and decides per category",
    "policy: unknown category, mode, or field is an error, never a silent default",
    "policy: CLI patch replaces whole categories only",
    "policy: one-time token allows exactly one matching call", "policy: context derivation may only narrow",
    "policy: audit event renders as one JSON line with escaped resource",
    "policy gate: missing context grants no category",
    "policy gate: native code needs explicit host authority and it does not flow to a child",
    "policy gate: denial is audited, token allows exactly once, base allow keeps token",
}
FD_MODES = ["missing", "denied", "managed", "trusted"]
EXPECTED = {
    "ambient": {f"ambient {m} {api}" for m in MODES for api in LAUNCH | MUTATORS | SATELLITE},
    "js": {f"emitted JS gate {x}" for x in ["missing", "restricted", "trusted", "conflict"]},
    "interpreter": {f"interpreter {x} (rc={y})" for x, y in
                    [("missing", 41), ("deny", 41), ("allow", 42), ("trusted", 42)]},
    "authority": {"missing", "deny", "read", "managed", "trusted", "conflicting configuration rejected at startup"},
    "content": {f"content {m} {api}" for m in ["missing", "deny", "unbound", "scoped", "managed", "trusted"]
                for api in ["bytes", "text", "base64", "out-bytes", "out-text", "out-base64"]}
               | {f"content {m} independent-cursor-and-limit" for m in ["scoped", "managed", "trusted"]}
               | {"content scoped unbound-resources-preserved", "content scoped second-file-multichunk", "content wrong-object startup-rejected",
                  "content unconfigured startup-rejected"},
    "metadata": {f"metadata {x}" for x in ["none", "deny", "all", "scoped"]},
    "removal": {f"{x} {y}" for x in ["missing", "denied", "read-only", "scoped", "managed-all", "trusted"]
                for y in ["file", "nested-file-alias", "empty-dir", "recursive-dir", "recursive-path", "other-file", "exact-file"]}
               | {"scoped grant-root-and-recursive-contents-preserved"},
    "descriptor": {f"generic {x} {y}" for x in FD_MODES for y in
                   ["from-raw", "dup-raw", "close-raw", "as-raw", "into-raw"]}
                  | {f"{x} {y}" for x in FD_MODES for y in
                   ["file", "tcp-listener", "tcp-stream", "udp", "unix-listener", "unix-stream", "unix-datagram"]},
}


def same_names(expected, passes, skips=(), allowed_skips=()):
    if bad := set(skips) - set(allowed_skips):
        raise ValueError("unauthorized skips: " + repr(sorted(bad)))
    counts = Counter([*passes, *skips])
    if set(counts) != expected or any(n != 1 for n in counts.values()):
        raise ValueError(f"missing={sorted(expected-set(counts))}; unexpected={sorted(set(counts)-expected)}; "
                         f"duplicates={sorted(k for k,n in counts.items() if n != 1)}")


def verify(directory, partial):
    total = omitted = 0
    for suite, expected in EXPECTED.items():
        lines = (directory / (suite + ".log")).read_text().splitlines()
        passes = [s[5:] for s in lines if s.startswith("PASS ")]
        skips = [s[5:].split(": ",1)[0] for s in lines if s.startswith("SKIP ")]
        tolerated = {f"{m} unix-listener" for m in FD_MODES} if suite == "descriptor" and partial else set()
        same_names(expected, passes, skips, tolerated)
        print(f"named {suite}: {len(passes)} passed, {len(skips)} skipped")
        total += len(passes)
        omitted += len(skips)
    lines = (directory / "core.log").read_text().splitlines()
    actual = [m.group(1) for line in lines if (m := re.fullmatch(r"\d+/\d+ sa_policy\.test\.(.+)\.\.\.OK", line))]
    same_names(POLICY_TESTS, actual)
    print(f"named core: {len(actual)} passed")
    print(f"runtime receipts: {total + len(actual)} named passes, {omitted} skips")
    return total + len(actual), omitted


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("directory", type=Path)
    ap.add_argument("--allow-unavailable", action="store_true",
                    help="only the known Unix listener fixture may skip, only in a declared partial run")
    a=ap.parse_args()
    verify(a.directory, a.allow_unavailable)
