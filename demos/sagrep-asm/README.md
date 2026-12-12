# sagrep demo

A literal-search tool written in SA/SLA (`sagrep.sla`), with a small C platform shim (`platform.c` / `platform.sai`) for argc/argv/stat. Source lives in this directory; no binary is committed.

## Build

    sh build.sh llvm    # LLVM backend -> ./sagrep
    sh build.sh asm     # asm backend -> ./sagrep-asm

Toolchain paths default to the 25027 box layout and can be overridden with `SA_SLA` (SLA frontend) and `SA_NATIVE` (native backend) environment variables.

## Usage

    sagrep [opts] PATTERN [FILE...]
    sagrep -r PATTERN DIR
    sagrep -n -i -c -F -l PATTERN FILE...
    sagrep --files DIR

Reads stdin when no file is given. Output and exit codes follow grep conventions.

## Verification

`verify.py` runs correctness comparisons against GNU grep and same-window benchmarks against ripgrep / bgrep. `RESULT.md` is the measurement record. See the sala topic "sagrep" for the honest performance summary: on a clean 8-core box it beats ripgrep 14.1.0 in every measured cell and bgrep 0.1.7 in 7 of 8 cells; the low-hit cell still loses and optimisation is paused pending instruction. It is not claimed to beat bgrep everywhere.
