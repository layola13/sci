#!/usr/bin/env python3
"""The same hosted source must use its selected, valid SDK on warm A/B/A builds."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("--sa", "--sdk", "--work-dir"):
        parser.add_argument(name, type=Path, required=True)
    args = parser.parse_args()
    sa, sdk = args.sa.resolve(strict=True), args.sdk.resolve(strict=True)
    args.work_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.work_dir, prefix="hosted-sdk-") as tmp:
        work = Path(tmp).resolve()
        src = work / "app.sa"
        src.write_text('@import "sa_std/owned_sci_fixture_layout.sal"\n@main() -> i32:\nL_ENTRY:\n'
                       '    x = alloc OwnedSize\n    store x+8, OwnedValue as u64\n'
                       '    value = load x+8 as u64\n    return value\n')
        for label, expected in (("A", 43), ("B", 47)):
            shadow = work / label
            shadow.mkdir()
            for child in sdk.iterdir():
                (shadow / child.name).symlink_to(child.resolve(), target_is_directory=child.is_dir())
            own = shadow / "owned_sci_fixture_layout.sal"
            if own.exists() or own.is_symlink():
                raise RuntimeError("SDK already contains reserved fixture name")
            own.write_text(f"#def OwnedSize = 24\n#def OwnedValue = {expected}\n")
        (work / "cache").mkdir()
        for label, expected in (("A", 43), ("B", 47), ("A", 43)):
            binary = work / f"app-{label}"
            env = dict(os.environ, SA_STD_DIR=str(work/label), SA_STD_FLATTEN_CACHE_DIR=str(work/"cache"))
            subprocess.run([sa, "build-asm", src, "--asm-driver=hosted", "-o", binary],
                           check=True, timeout=90, env=env)
            actual = subprocess.run([binary], timeout=10).returncode
            if actual != expected:
                raise SystemExit(f"selected SDK {label}: expected {expected}, got {actual}")
            print(f"PASS installed SDK {label}: {expected}", flush=True)

if __name__ == "__main__":
    main()
