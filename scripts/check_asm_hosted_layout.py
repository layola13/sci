#!/usr/bin/env python3
"""Run regular imported-layout programs through the official hosted ASM driver.

Provide a built CLI and the normal hosted SDK (SA_STD_DIR and, if not installed
beside it, SA_ASM_MODULES_ARCHIVE). Intermediate output lives under --work-dir.
"""
from argparse import ArgumentParser
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--sa", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    args = parser.parse_args()
    compiler = args.sa.resolve(strict=True)
    fixtures = Path(__file__).resolve().parents[1] / "tests/fixtures/asm_hosted_imports"
    args.work_dir.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=args.work_dir, prefix="asm-layout-") as folder:
        cases = [(name, expected, None) for name, expected in
                 (("main", 37), ("boxed_layout", 42), ("nested_contract", 42), ("real_vec_clone", 0))]
        cases += [("borrowed_frame_copy", 37, mode) for mode in ("off", "roundtrip", "basic")]
        for name, expected, mode in cases:
            label = name if mode is None else f"{name}-{mode}"
            program = Path(folder).resolve() / label
            options = [] if mode is None else ["--asm-opt=" + mode]
            run([compiler, "build-asm", fixtures / (name + ".sa"), "--asm-driver=hosted",
                 *options, "-o", program], timeout=90, check=True)
            actual = run([program], timeout=10).returncode
            if actual != expected:
                raise SystemExit(f"{label}: expected {expected}, got {actual}")
            print(f"PASS {label}: {actual}", flush=True)

if __name__ == "__main__":
    main()
