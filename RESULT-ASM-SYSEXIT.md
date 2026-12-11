# RESULT — 补齐 sa_sys_exit 的 asm 路符号面（分支 `cb-asm-exit`，基点 `20e6e65`）

## 1. 缺口与判定

`20e6e65` 已在 `libsa_std.a` 导出 `sa_sys_exit`（LLVM 路可用），但 asm 三驱动
（`system` / `zigcc` / `lld`）都只链 `libsa_std_asm.a`，该归档无此符号。
基点实测（ReleaseFast `zig-out/bin/sa`，`bash experiments/sa-sys-exit/run_probes.sh`）：

- `nm artifacts/sa_std/libsa_std_asm.a | grep -w sa_sys_exit` → **ABSENT**
- LLVM 腿 5/5 PASS（42 / 44 / 255 / 0 / 7）
- asm/system 腿：`p_exit42/p_exit300/p_exit_neg1/p_exit0` 全部 BUILDFAIL，错误为
  `ld: ... undefined reference to 'sa_sys_exit'`；仅 `p_noexit` 控制探针 exit 7。

即：符号缺失是真实的链接失败，不是“静默缺失”的猜测。

## 2. 改动清单

| 文件 | 作用 |
| --- | --- |
| `experiments/asm_exp/sa_rtrest.c` | 在并入 `libsa_std_asm.a` 的 freestanding C 运行时层实现 `sa_sys_exit`：`SYS_exit_group`(231) 裸系统调用，code 先按 u8 截断，`__builtin_unreachable()` 表达 noreturn；不引入 libc/crt 对象。与 `src/runtime/sa_std/std_process.zig` 的 LLVM 实现语义一致。 |
| `src/cli/build_asm_link.zig` | 链接前扫描发射出的 asm；若含 `call sa_sys_exit` 但 `libsa_std_asm.a` 不可用（该归档仅 host linux x86-64 构建），以具名诊断 `error[asm-link]: UnsupportedSysExitSymbol` 拒绝，而不是让 `ld` 报裸 undefined reference。附单测。 |
| `experiments/sa-sys-exit/run_asm_probes.sh` | 新增 asm 臂：符号扫描 + 5 探针 × 3 驱动 = 15 项门控。 |
| `experiments/sa-sys-exit/run_probes.sh` | LLVM 腿保留；asm 腿由 report-only 改为门控调用 `run_asm_probes.sh`；失败时整体非 0。 |
| `experiments/sa-sys-exit/CLAIMS.md` | 增加 C7–C10（归档符号、三驱动、具名拒绝、无误拒绝）。 |
| `.gitignore` | 忽略 `experiments/sa-sys-exit/out/` 生成物。 |

## 3. 逐条验收（最终二进制，ReleaseFast `zig-out/bin/sa`）

构建：`zig build -Doptimize=ReleaseFast -j8 --summary all` → RC=0；`zig build` 的
`asm-std-archive` 步骤每次 install 都重跑 prep，故 `sa_rtrest.c` 的改动会进入归档。

### 3.1 符号面

```
$ nm artifacts/sa_std/libsa_std_asm.a | grep -w sa_sys_exit
0000000000001df0 T sa_sys_exit
```

### 3.2 三驱动 × 探针（要求中的 0 / 7 / 300截断44 三探针）

```
$ bash experiments/sa-sys-exit/run_asm_probes.sh
PASS libsa_std_asm.a exports T sa_sys_exit
PASS p_exit0    expect=0  asm/system=0  asm/zigcc=0  asm/lld=0
PASS p_noexit   expect=7  asm/system=7  asm/zigcc=7  asm/lld=7
PASS p_exit300  expect=44 asm/system=44 asm/zigcc=44 asm/lld=44
PASS p_exit42   expect=42 asm/system=42 asm/zigcc=42 asm/lld=42
PASS p_exit_neg1 expect=255 asm/system=255 asm/zigcc=255 asm/lld=255
ASM TOTAL pass=15 fail=0
```

### 3.3 LLVM 路不回归 + 合并门控

```
$ bash experiments/sa-sys-exit/run_probes.sh
PASS p_exit42=42  p_exit300=44  p_exit_neg1=255  p_exit0=0  p_noexit=7  (llvm)
ASM TOTAL pass=15 fail=0
TOTAL pass=20 fail=0
```

### 3.4 不支持目标的具名拒绝（C9/C10）

临时把 `artifacts/sa_std/libsa_std_asm.a` 移走后（随后原样恢复，`nm` 复核符号仍在）：

```
$ sa build-asm --asm-driver=system -o p_exit42.exe p_exit42.sa
rc=1
error[asm-link]: UnsupportedSysExitSymbol: sa_sys_exit needs libsa_std_asm.a (host linux-x86-64 only); rebuild with `zig build` or use the LLVM route

$ sa build-asm --asm-driver=system -o p_noexit.exe p_noexit.sa && ./p_noexit.exe
rc=7        # 无 collateral rejection
```

该负向用例未放进常规 harness，避免脚本移动共享归档；证据以本节为准。

## 4. Canary: GREEN

预推 canary 套件（`/media/vdb/sa-build-threshold/canary-kit/run_canary.sh` 的可写副本，
`/tmp/canary-` 前缀改写为 `/tmp/asmexit-canary-`，SAB_VALVE 保持 sealed）：

- `SCI_TREE=/media/vdb/cb-asm-exit/sci`
- `SLA_TREE=/tmp/asmexit-canary-sla`（`sa_plugin_sla` 可写副本，插件 sla 0.1.8）
- `HOME=/tmp/asmexit-canary-home`（可写副本，已装 SLA 插件）
- `CANARY_SAB=sealed`，node `v24.20.0`，wasmtime `/content/tools/wasmtime/wasmtime`
- wasm32-wasi 归档：`zig build -Dtarget=wasm32-wasi -Doptimize=ReleaseFast sa-std-static`
  产物已 stage 到 `artifacts/sa_std/wasm32-wasi/libsa_std.a`

结果（`CANARY_RC=0`）：

```
CANARY PASS: thread_spawn [sa] / go_spawn [sa] / barrier123 [sa]
CANARY PASS: exe spawn42 / exe hello / exe barrier123_exe
CANARY PASS: js vec_mem_free / wasm fib
CANARY SKIP: 5 SAB-route cells
CANARY GATE: GREEN
```

## 5. 定向测试与已知基线失败

- `zig build asm-backend-test --summary all` → `Build Summary: 3/3 steps succeeded; 60/60 tests passed`。
- `zig build cli-asm-link --summary all` → `7/8 tests passed; 1 failed`。唯一失败是
  `src/driver/zigcc.zig:689`「argv helpers choose the requested optimization」：
  `-g` + `.release_fast` 期望 `-O0`，实得 `-O3`。该断言与 commit `5d148e5`
  （`-g` 不再强制覆盖显式 release level）已不一致，**与本次改动无关**。
  用 `git worktree add --detach /tmp/sa-base-check HEAD` 在基点复跑 → `6/7`，同一条失败；
  本次新增的 `asm sys_exit reference scan detects direct calls only` 通过（7/8）。
- 未跑全量 `zig build test`；可移植面未改 Zig 运行时/头文件，仅改 asm 链接层与 C 运行时对象。

## 6. 边界与诚实声明

- `sa_sys_exit` 的 asm 实现依赖 host linux x86-64（`libsa_std_asm.a` 本身的构建限制）；
  其它目标走 `UnsupportedSysExitSymbol` 具名拒绝，不做静默降级。
- 具名拒绝依赖发射文本中的 `call sa_sys_exit` 模式；发射器写法改变时需同步该扫描。
- 归档由 `zig build` 的 prep 步骤生成，未提交二进制；从干净树验收须先完整 `zig build`。

## 7. 结论

要求 ①（三驱动链接并运行 0/7/300→44 三探针，且不支持目标具名拒绝）、②（探针入仓并加 asm 臂）、
③（canary GREEN）、④（写 RESULT 并提交 cb-asm-exit）均已完成。
