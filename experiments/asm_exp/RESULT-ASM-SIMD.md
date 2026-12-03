# ASM 队列 41e：补齐四个检索/编解码宿主符号（分支 `asm-host`，基点 `34058837`）

纪律：只走 asm 路（`emit_x86 → as --64 → ld -static → run`），**未调用 LLVM**。
发射器由当前 HEAD 的 `asm_emit_cli.zig` 以 `-O ReleaseFast` 重建到
`/tmp/asm_emit_simd`；所有语料逐个串行，包在 `ulimit -v 8000000`（8 GB）地址空间
护栏内，未见进程异常膨胀。41d 已把静态堆从 64 KiB 放到 8 MiB，本段不再受堆上限堵点影响。

## 1. 实现落点与语义要点

四个符号全部落在宿主层既有位置
`experiments/asm_exp/link_model.py::RUNTIME_STUB`（→ `sa_std_runtime.o`），
未改发射器、未改 `.sa` 语义、未新开模块。

| 符号 | 落点 | 签名（来自 sa_std / 调用点声明） | 语义 |
| --- | --- | --- | --- |
| `sa_b64dec` | `link_model.py:558` | `(in_ptr: ptr, in_len: u64, out_ptr: ptr) -> u64` | Node `Buffer.write(..., "base64")` 语义（`src/emit_js/shims_misc_chan_mem_globals.zig:286`）：跳过非法字符（含空白）；`=` 为填充并终止；末尾 2/3 个 sextet 产出 1/2 字节；`len>4` 且输出不足 `(len-4)/4` 时返回 0，对齐 shim 的短输出 trap |
| `sa_b64dec_simd` | `link_model.py:507` | `(in_ptr: ptr, in_len: u64, out_ptr: ptr) -> u64` | Zig `b64_simd.zig::sa_b64dec_simd:16` 标量路径语义：严格 4 字符一组，遇首个非法字符（含 `=`）即停，返回已写字节数；`in`/`out` 空指针或 `len==0` 返回 0 |
| `sa_mfind_u8` | `link_model.py:620` | `(hay: ptr, hay_len: u64, ndl: ptr, ndl_len: u64) -> u64` | `text_util.zig::sa_mfind_u8:318` / JS shim 语义：首个匹配下标；空 needle→0；needle 过长或空指针→`hay_len`；未命中→`hay_len`（一过末端哨兵） |
| `sa_mfind_u32` | `link_model.py:664` | `(ptr: ptr, len: u64, needle: u64) -> u64` | JS shim `sa_mfind_u32:459` 语义：按 u32 元素扫描，needle 取低 32 位（`>>> 0`）；首个匹配下标，未命中→`len` |

实现细节：`B64SEXT_AL` 宏把字符映射为 0..63，非法置 255 哨兵；
`B64_EMIT1/2/3` 宏做 sextet→字节打包。均只用 SysV AMD64 caller-saved 寄存器，
栈平衡，无空壳返回。

## 2. 行为测试（固定向量，逐字节核对）

验收器 `experiments/asm_exp/verify_simd_symbols.py`（`--prep` 可重建归档），
四个语料在 `experiments/asm_exp/programs/`，均按 asm 路编译运行，
stdout 与固定期望逐字节相等（`match=true`，`run_rc=0`）：

| 语料 | 向量与核对点 | 期望 stdout | asm 编译 (ms) |
| --- | --- | --- | ---: |
| `sy_b64dec.sa` | `TWFu`→3 字节 77/97/110；`TWE=`→2 字节 77/97（填充）；`TQ==`→1 字节 77（双填充）；`BB!BBBB`→4 字节 4/16/65/4（跳过非法）；`!!!!!!!!`→0（短输出） | `3\n77\n97\n110\n2\n77\n97\n1\n77\n4\n4\n16\n65\n4\n0\n` | 12.906 |
| `sy_b64dec_simd.sa` | `BBBB`→3 字节 4/16/65；`BBBB!!!!`→同（尾部非法处停）；`BB!BBBB`→0；`TWE=`→0（`=` 非法）；`ABCDabcd01236789`→12 字节 0/16/131/105/183/29/211/93/183/235/191/61（同 `tests_codec.zig` 定向量） | `3\n4\n16\n65\n3\n4\n16\n65\n0\n0\n12\n0\n16\n131\n105\n183\n29\n211\n93\n183\n235\n191\n61\n` | 15.323 |
| `sy_mfind_u8.sa` | `hay="abcdefghij"` + `def`→3、+ `xyz`→10（无匹配）、+ 空 needle→0、+ 11 字节 needle→10；`[0,1,2,3,4,3,2,1,0]`+`[3,2,1]`→5（重复取首个）；`ababab`+`ab`→0 | `3\n10\n0\n10\n5\n0\n` | 10.608 |
| `sy_mfind_u32.sa` | `[10,20,30,40,50]` + 30→2、+ 99→5（无匹配）、+ 10→0、+ `0x100000014`→1（低 32 位截断）；`[7,7,7,7]`+7→0 | `2\n5\n0\n1\n0\n` | 13.082 |

`verify_simd_symbols.py` 退出码 0，四行 `match=true`。
测试语料编写时绕开发射器一处既有怪癖：`call @f(x as u64)` 会把实参发成
`movq 0(%rbp), %rdi`（cast 在调用点操作数位置失效），故先赋给临时变量再传参；
这属发射器测试语料写法约束，与本次符号实现无关。

## 3. compare 族复跑（此前被 64 KiB 堆上限堵住的全部语料）

逐个串行、长超时（120 s）直跑，42 份 `demos/compare/*.sa` 全部复跑。
下列 21 份 b64/find 语料此前均为 `HOST`（未定义符号），现全部 `PASS_LINK`、`rc=0`
且输出与语料内固定校验值一致：

| 语料 | verdict | rc | stdout | 运行 (ms) |
| --- | --- | ---: | --- | ---: |
| `peer_b64.sa` | PASS_LINK | 0 | `B64 OK\n` | 208.0 |
| `peer_b645000.sa` | PASS_LINK | 0 | `B64 OK\n` | 2418.7 |
| `peer_b64bad.sa` | PASS_LINK | 0 | `B64B OK\n` | 0.8 |
| `peer_b64mid.sa` | PASS_LINK | 0 | `B64M OK\n` | 0.9 |
| `peer_b64n.sa` | PASS_LINK | 0 | `B64N OK\n` | 112.8 |
| `peer_b64n5000.sa` | PASS_LINK | 0 | `B64N OK\n` | 1502.7 |
| `peer_b64n20000.sa` | PASS_LINK | 0 | `B64N OK\n` | 6716.4 |
| `peer_b64nbig.sa` | PASS_LINK | 0 | `B64BIG OK` | 95.2 |
| `peer_b64t.sa` | PASS_LINK | 0 | `B64T OK\n` | 1.1 |
| `peer_findj.sa` | PASS_LINK | 0 | `FINDJ OK\n` | 52.0 |
| `peer_findj5000.sa` | PASS_LINK | 0 | `FINDJ OK\n` | 72.0 |
| `peer_findjh.sa` | PASS_LINK | 0 | `FINDH OK\n` | 0.8 |
| `peer_findm.sa` | PASS_LINK | 0 | `FINDM OK` | 7.8 |
| `peer_findm5000.sa` | PASS_LINK | 0 | `FINDM OK` | 78.1 |
| `peer_findm100k.sa` | PASS_LINK | 0 | `FINDM OK` | 978.5 |
| `peer_findn.sa` | PASS_LINK | 0 | `FIND OK\n` | 121.2 |
| `peer_findn5000.sa` | PASS_LINK | 0 | `FIND OK\n` | 396.5 |
| `peer_findr.sa` | PASS_LINK | 0 | `FINDR OK\n` | 14.4 |
| `peer_findr20000.sa` | PASS_LINK | 0 | `FINDR OK\n` | 93.2 |
| `peer_findu32.sa` | PASS_LINK | 0 | `FINDU OK\n` | 0.9 |
| `peer_findu325000.sa` | PASS_LINK | 0 | `FINDU OK\n` | 1.9 |

注意 `peer_findm*` 的语料自身只打印 8 字节 `FINDM OK`（无换行），
`peer_b64nbig` 打印 9 字节 `B64BIG OK`（无换行），非测试截断。
42 份中的其余项状态未变：`bench`(rc=128)、`big_bench`(rc=112)、`macro_hell`(HOST)、
`peer_esc*`(HOST)、`peer_hexbad`/`peer_hexmid`/`peer_hext`(rc=1) 均为既有失败，
与基线一致；`peer_hexn20000`/`peer_hexs5000` 在验收器 1.5 s 上限下仍为
`timeout`，改为 120 s 直跑后输出正确、rc=0（41d 已记录，本段复现）。

## 4. 既有测试与语料失败名字集合不新增

口径：同一发射器 `/tmp/asm_emit_simd`，隔离 `OUT`，逐个串行重放两次
`prep()` + 全量 emit/as/ld/run，比较 `(verdict, run_rc, stdout[:80])`：

- 基线：把 `HEAD`（`34058837`）的 `link_model.py` 取出为独立模块，装配出
  **改动前**运行时；扫描 `/tmp/failall_oldrt.json`。
- 本段：改动后运行时；扫描 `/tmp/failall_simd.json`。

| 指标 | 数量 |
| --- | ---: |
| 两次均覆盖的语料 | 4947（4943 既有 + 4 个本段新增行为测试） |
| 基线失败名集 | 1106 |
| 本段失败名集 | 1086 |
| **新出现失败（倒退）** | **0** |
| 修复（不再失败） | 20（16 个 compare 族 + 4 个本段新增测试） |

全量 `(verdict, run_rc, stdout[:80])` 三元组共 23 项变化：20 项失败转通过，
另 3 项（`peer_b645000`、`peer_b64n20000`、`peer_b64n5000`）由 `HOST` 变为
`timeout`（验收器 1.5 s 上限，按失败计；120 s 直跑输出正确，见 §3）；
其余 4924 项三元组完全一致。
定点复验：`zig test src/emit_x86/mod.zig` 32/32、`encoder.zig` 1/1 通过；
`link_model.py` / `verify_simd_symbols.py` 语法编译通过。

透明记录：上一轮遗留的 `/tmp/failall_new.json` 与本段有 12 项看似「倒退」
（9 个 `*_dynamically_sized_types/custom_dst*` 输出 `error\n`、`macro_core`
rc=103、`oop_macros_fixture` rc=1、`std_hashmap_del_str` 变 HOST）。
用**本段发射器 + 改动前运行时**逐项重跑，这 12 项同样失败，说明它们是
旧快照的环境/发射器差异，而非本次符号实现引入；同发射器基线对照才是有效口径。

## 5. 纪律与交付

- 全程只测 asm 路，未跑 LLVM、未做 asm/LLVM 对拍。
- 所有语料逐个串行，未并行；`ulimit -v 8000000` 护栏；未见内存异常膨胀。
- 改动仅 `experiments/asm_exp/link_model.py`（`RUNTIME_STUB`）、
  4 个 `programs/sy_*.sa` 行为测试、`verify_simd_symbols.py` 与本文件。
- 工作区残留 `experiments/sa2/` 属他人/主会话，全程未碰、未纳入提交。
- 本地提交信息：`asm: implement b64dec and mfind host symbols`（未 push）。
