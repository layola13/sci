#!/usr/bin/env python3
"""Freeze the *declared* fs/net/dl/fd ABI and distinguish tested from unreviewed.

Default: compare the working tree to the committed ledger. Optionally inspect
the freshly linked Linux static archive. Neither check substitutes for running
the marked fixture: a symbol present in an archive says nothing about policy.
"""
import argparse
import collections
import hashlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "src/runtime"
LEDGER = ROOT / "tools/policy/surface-ledger.tsv"
SIGNATURE = r"sa_(?:std_)?(?:fs|net|dl|fd)_[A-Za-z0-9_]+"
HEADER = re.compile(r"\b(" + SIGNATURE + r")\s*\(")
EXPORT = re.compile(r"(?m)^pub export fn\s+(" + SIGNATURE + r")\(")
# Each entry names an executable acceptance fixture, not a code-pattern guess.
# Unlisted symbols and all Windows sources remain unreviewed for enforcement.
CASES = {}


def claim(state, fixture, names):
    for name in names.split():
        if name in CASES:
            raise ValueError(f"duplicate claim {name}")
        CASES[name] = (state, fixture)


claim("host-gate-tested", "normal-authorization.sh", "sa_dl_open sa_dl_sym")
claim("cleanup-tested", "normal-authorization.sh", "sa_dl_close")
claim("policy-only-not-object-bound", "normal-authorization.sh", "sa_std_fs_open_read")
claim("brokered-exact-read-tested", "content-scope.py",
      """sa_fs_read_file sa_fs_read_to_string sa_fs_read_file_base64
      sa_std_fs_read_file sa_std_fs_read_to_string sa_std_fs_read_file_base64""")
claim("object-tested", "metadata-scope.sh", "sa_std_fs_exists sa_std_fs_try_exists sa_std_fs_len")
claim("host-gate-tested", "fd-import.sh",
      """sa_std_fs_file_from_raw_fd sa_std_net_tcp_listener_from_raw_fd
      sa_std_net_tcp_stream_from_raw_fd sa_std_net_udp_from_raw_fd
      sa_std_net_unix_stream_from_raw_fd sa_std_net_unix_datagram_from_raw_fd""")
claim("gate-present-host-fixture-unavailable", "fd-import.sh", "sa_std_net_unix_listener_from_raw_fd")
claim("host-gate-tested", "fd-import.sh",
      "sa_std_fd_as_raw sa_std_fd_into_raw sa_std_fd_from_raw sa_std_fd_dup_raw sa_std_fd_close_raw")
claim("managed-ownership-tested", "fd-import.sh", "sa_std_fd_dup")
claim("object-tested", "remove-scope.sh", "sa_std_fs_remove sa_fs_remove_file sa_fs_remove_dir")
claim("scoped-deny-only", "remove-scope.sh", "sa_fs_remove_dir_all sa_fs_remove_path")

# An edit to these shared decisions or to a cited fixture invalidates the
# frozen evidence stamp even if no public function was renamed or moved.
EVIDENCE = [
    "src/runtime/sa_policy.zig", "src/runtime/sa_std/hub.zig",
    "src/runtime/sa_std/policy.zig", "src/runtime/sa_std/fs_read_scope.zig",
    "src/runtime/sa_std/core_misc.zig", "src/interp/installpolicyfromenv.zig", "src/emit_js/runtime_policy.zig",
    "tools/policy/content-scope.c",
    "tools/policy/fd-generic.c", "tools/policy/fd-import.c", "tools/policy/remove-scope.c",
]


def scan():
    h = set(HEADER.findall((RUNTIME / "sa_std.h").read_text()))
    sources = collections.defaultdict(lambda: collections.defaultdict(set))
    for path in sorted(RUNTIME.rglob("*.zig")):
        relative = path.relative_to(RUNTIME)
        name = path.name
        if (name.startswith("test") or name.endswith(("_test.zig", "_tests.zig", "_test_root.zig"))
                or "tests" in relative.parts):
            continue
        lane = "windows" if relative.parts[0] == "sa_std_windows" else "runtime"
        for symbol in EXPORT.findall(path.read_text()):
            sources[symbol][lane].add(relative.as_posix())
    return h, sources


def materialize(header, sources):
    names = sorted(header | sources.keys())
    if missing := CASES.keys() - set(names):
        raise ValueError("missing reviewed interface: " + ", ".join(sorted(missing)))
    evidence = set(EVIDENCE)
    for name, (_, receipt) in CASES.items():
        if not sources[name]["runtime"] or name not in header:
            raise ValueError(f"{name} has no declaration or native source")
        evidence.update("src/runtime/" + x for x in sources[name]["runtime"])
        evidence.add("tools/policy/" + receipt)
    material = ["# schema 1: named families fs/net/dl/fd only; not blanket runtime coverage"]
    for path in sorted(evidence):
        digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
        material.append(f"# evidence\t{digest}\t{path}")
    material.append("symbol\theader\truntime_source\twindows_source\tlinux_stage\tfixture")
    for name in names:
        stage, fixture = CASES.get(name, ("unreviewed", "-"))
        locations = sources[name]
        material.append("\t".join([name, "yes" if name in header else "no",
                       ",".join(sorted(locations["runtime"])) or "-",
                       ",".join(sorted(locations["windows"])) or "-", stage, fixture]))
    return "\n".join(material) + "\n"


def linked(archive, nm="nm"):
    output = subprocess.run([nm, "-g", "--defined-only", str(archive)], check=True,
                            text=True, capture_output=True).stdout
    return {words[-1] for line in output.splitlines() if len(words := line.split()) >= 3
            and re.fullmatch(SIGNATURE, words[-1])}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--archive", type=Path, help="the independently built target archive")
    ap.add_argument("--target", choices=["linux", "windows", "wasi"], default="linux")
    ap.add_argument("--nm", default="nm", help="object-aware nm (e.g. llvm-nm for wasm)")
    ap.add_argument("--refresh-reviewed", action="store_true",
                    help="regenerate only after re-running all cited real fixtures and reviewing the diff")
    args = ap.parse_args()
    header, sources = scan()
    text = materialize(header, sources)
    if args.refresh_reviewed:
        LEDGER.write_text(text)
    if not LEDGER.exists() or LEDGER.read_text() != text:
        print("ABI or evidence drift: review symbol changes and rerun affected real fixtures before refreshing.", file=sys.stderr)
        return 1
    counts = collections.Counter(CASES.get(s, ("unreviewed", "-"))[0] for s in header | sources.keys())
    print("header:", len(header), "distinct source exports:", len(sources))
    for k, n in sorted(counts.items()):
        print(f"{k}: {n}")
    if args.archive:
        symbols = linked(args.archive, args.nm)
        lane = "windows" if args.target == "windows" else "runtime"
        declared = {n for n, loc in sources.items() if loc[lane]}
        print(f"{args.target} source candidates: {len(declared)}; actual family symbols: {len(symbols)}; "
              f"matched header: {len(symbols & header)}/{len(header)}", flush=True)
        if symbols != header or symbols != declared:
            print("missing public symbols:", sorted(header - symbols), file=sys.stderr)
            print("declared target symbols missing:", sorted(declared - symbols), file=sys.stderr)
            print("matching linked symbols without header or target declaration:",
                  sorted(symbols - header | symbols - declared), file=sys.stderr)
            return 1
        print(f"matched {args.target} archive symbols:", len(symbols))
    return 0


if __name__ == "__main__":
    sys.exit(main())
