# ASM 队列 41d：解除静态堆 64 KiB 上限（分支 `asm-host`，基点 `31662bf4`）

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
语料逐个串行，加 `ulimit -v 8000000`（8 GB）地址空间护栏，未见进程异常膨胀。
全程只改发射器 `src/emit_x86/mod.zig` 的堆尺寸与对应单测断言，不改 `.sa` 语义、
不改链接模型、不改宿主运行时符号。所有 `ms` 为单次墙钟计时。

## 1. 动手前证据核对（`RESULT-ASM-SYMBOLS.md` 卡点 C）

卡点 C 原文：`demos/compare/peer_hex.sa` `run_rc=-11 stdout=b''`（SIGSEGV），
发射器 `.lcomm __sa_heap, 65536`，该语料 `alloc 65536` + `alloc 32768` = 98304 B。

- 证据文件在 `asm-host` 分支，任务提及头 `8d585ec1`；实际 HEAD 已前进三笔
  （`0db0226f` 真实 realloc、`c70c6de4` provenance 注、`31662bf4` 指针间接写修复），
  本段以 `31662bf4` 为基点。
- 行号漂移：卡点记 `src/emit_x86/mod.zig:1494`，当前树中该 `.lcomm` 实为
  `mod.zig:1510`（先前提交推后 16 行）。基线发射器 `/tmp/asm_emit_heap_base`
  由当前 HEAD 源码 `-O ReleaseFast` 重建，发射 `peer_hex.sa` 确认
  `addq $65536, __sa_heap_off(%rip)` + `addq $32768, __sa_heap_off(%rip)`。

## 2. 全部 asm 语料单程序堆需求普查（定尺寸依据）

逐个发射 `sa_std`(285) / `tests`(695) / `demos`(3912) /
`experiments/asm_exp`(51) 共 **4943** 个 `.sa` 到临时 `.s`，求和
`addq $N, __sa_heap_off(%rip)`（该语句即 `alloc N` 的发出形态，已含 #def 展开
与 `stackAllocSize` 解析）。4940 发射成功，3 个失败为既有不支持语法
（`demos/support/mpsc_probe.sa` / `forbidden_brace.sa` /
`demos/js/support_mpsc_probe/main.sa`，`UnsupportedLine`/`UnsupportedOp`），与堆无关。

| 语料（按单程序需求降序） | 堆需求 (B) | 组成 |
| --- | ---: | --- |
| `demos/compare/peer_b64nbig.sa` | **7,340,032**（7 MiB，全局最大） | 4,194,304 + 3,145,728 |
| `demos/compare/peer_hexbig.sa` / `peer_hexnbig.sa` | 6,291,456（6 MiB） | 4,194,304 + 2,097,152 |
| `demos/compare/peer_esc.sa` / `peer_esc500.sa` | 458,752 | 393,216 + 65,536 |
| `demos/compare/peer_b64n*.sa` 等 8 份 | 114,688 | 65,536 + 49,152 |
| `demos/compare/peer_hex*.sa` 等 9 份（含卡点 C 的 `peer_hex.sa`） | 98,304 | 65,536 + 32,768 |
| `demos/compare/peer_findu32*.sa` | 16,384 | 单块 |
| `tests/unit_framework/std_string_macro_surface.sa` | 10,312 | 650 块，最大单块 16 B |

下界说明：21 处 `alloc` 落在回跳循环体内（tree_sitter 助手 18 处 +
`467_callback_accum_loop` 3 处），单块最大 64 B；静态求和是下界，但按最大块计
即便万次级迭代也远低于新尺寸。原始普查 JSON：`/tmp/heap_survey.json`。

## 3. 新尺寸与 64 KiB 之外写死上限登记

新尺寸 **8 MiB = 8,388,608 B**（`.lcomm __sa_heap, 8388608`，`mod.zig:1512`；
理由注释 `mod.zig:1508`；单测断言同步于 `mod.zig:2201`）。
取实测最大 7 MiB 之上的最小 2 的幂：余量 1,048,576 B（约 14%），
bump 从 `off=8` 起，可用 8,388,600 B，足以覆盖最大需求。
`zig test src/emit_x86/mod.zig` **32/32 通过**。

| 项 | 位置 | 写死值 | 处理 |
| --- | --- | --- | --- |
| bump 偏移计数器 `__sa_heap_off` | `mod.zig:1513` | 8 B | 不变；无块头、无大小记账、无对齐，`free` 为 no-op（见 `RESULT-ASM-REALLOC.md` §2） |
| print 静态缓冲 `__pi_buf` | `mod.zig:1510` | 32 B | 不变 |
| fallible 静态缓冲 `__sa_fallible_buf` | `mod.zig:1512` | 16 B | 不变 |
| **realloc 竞技场 `__sa_realloc_arena`** | `experiments/asm_exp/link_model.py:114,138,151` | **64 KiB** | **登记未改**：属宿主验收层（`sa_std_runtime.o`），不是发射器；compare 族不经过 realloc，不在本段授权范围 |
| 栈帧 | `mod.zig:688` `frame = alignForward(-next_offset, 16)` | **无固定上限** | 由局部变量动态算出；最大实测 65,600 B（`demos/support/pthread_vtable_store`），非 64 KiB 硬限 |
| 源码输入上限 | `asm_emit_cli.zig:7` | 1 GB | 非堆限制，登记备查 |
| 堆符号可见性 | `.lcomm __sa_heap`（本地符号） | — | 每个对象各自一份 bump 堆；同一可执行文件可出现两份（程序对象 + 库对象，见 `RESULT-ASM-REALLOC.md` §2），bss 随实际链接对象数增长 |

## 4. compare 族复跑（确认能跑到输出）

旧发射器：9 个 hex 语料全部 `run_rc=-11 stdout=b''`（卡点 C 签名）。
新发射器（归档以新发射器 `--prep` 重建）：

| 语料 | 旧 | 新 | stdout |
| --- | --- | --- | --- |
| `peer_hex.sa` / `peer_hex5000.sa` | `-11` | `0` | `HEX OK\n` |
| `peer_hexbig.sa` / `peer_hexnbig.sa` | `-11` | `0` | `HEXBIG OK\n` |
| `peer_hexn.sa` / `peer_hexn5000.sa` | `-11` | `0` | `HEXN OK\n` |
| `peer_hexs.sa` | `-11` | `0` | `HEXS OK\n` |
| `peer_hexn20000.sa` / `peer_hexs5000.sa` | `-11` | `timeout`（验收器 1.5 s 上限） | 60 s 超时直接跑：`HEXN OK\n` / `HEXS OK\n`，rc=0 |

单项精确核对：`verify_host_symbols.py --rel demos/compare/peer_hex.sa 'HEX OK\n'`
→ `match=true`，`run_rc=0`，asm 编译 14.691 ms。
其余 b64 / findr / esc 族仍为 `HOST`（`sa_b64dec*`、`sa_mfind_*`、`sa_esc_html`
未补），属 `RESULT-ASM-SYMBOLS.md` §4 已知未补符号，非本段范围。

## 5. 既有 asm 语料失败名集不新增（全量对照）

对全部 **4943** 个语料，旧发射器与新发射器各自以 `prep()` 重建归档、
隔离 `OUT` 目录、逐个串行 emit+as+ld+run，比较
`(verdict, run_rc, stdout[:80])`（`/tmp/failall_old.json` / `/tmp/failall_new.json`）。

| 指标 | 数量 |
| --- | ---: |
| 旧失败名集 / 新失败名集 | 1304 / 1297 |
| **新出现失败（倒退）** | **0** |
| 修复（不再失败） | 7（§4 的 hex 族） |
| 状态变化但两边同属失败 | 2（`hexn20000`/`hexs5000`：`-11` → `timeout`，实际输出已正确） |

`collect(None)` 的 2256 子集两次结果逐字节一致。
结论：**既有 asm 语料失败名集未新增**，且净减少 7 项。

## 6. 新尺寸对产物大小与启动的影响

同一语料在两发射器下的静态产物（例：`demos/compare/peer_hex.exe`、
`demos/rosetta/01_hello_world/main.exe`）：

| 指标 | 旧（64 KiB） | 新（8 MiB） |
| --- | ---: | ---: |
| 文件字节 | 11,592 / 11,080 | 11,592 / 11,080（**不变**） |
| `.text` / `.data` | 1,973 / 72 | 1,973 / 72（不变） |
| `.bss` | 131,136 | 8,454,208（**+8,323,072 ≈ +7.94 MiB**） |

`.bss` 为 `NOBITS`，不占文件字节；内核懒零填，故文件体积与 `.text/.data`
完全不变，只增加虚拟地址空间。启动中位数（hello 语料，各 200 次）：
旧 **0.512 ms** → 新 **0.482 ms**，差异在噪声内，无可测退化。
`peer_hex` 运行时间由旧 `-11`/1.30 ms（立即崩）变为新 `rc=0`/88.01 ms 中位数
（500×64 KiB 的真实 hex 解码）——这是"跑到输出"的代价，非启动开销。

## 7. 纪律与交付

- 只测 asm 路，未跑 LLVM，未做 asm/LLVM 对拍。
- 全部语料逐个串行，未并行；`ulimit -v 8000000` 护栏；可用内存始终充裕，未见异常膨胀。
- 改动仅 `src/emit_x86/mod.zig`（堆尺寸、理由注释、单测断言）+ 本报告。
  未改 `.sa` 源码、链接模型、宿主运行时符号。
- 工作区残留 `experiments/sa2/`（未跟踪）属他人/主会话，全程未碰、未纳入提交。
  `link_model.py --prep` 曾连带重写已跟踪的 `RESULT_T5_LINK.md`，已 `git restore`
  还原（新扫描副本留 `/tmp/RESULT_T5_LINK_newscan.md`），不纳入本段提交。
- 本地提交信息：`asm: raise the static heap size in the x86 emitter`（未 push）。
