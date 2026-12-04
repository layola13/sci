# 任务 50 — 编译面整块拷贝原语（memcpy）与 slaredis 采用

分支：sci `memcpy-prim`（自 asm-host `90c6bb6a` 开出），slaredis `memcpy-adopt`
（自 `15f0436` 开出）。两仓均为本地提交，未 push。

依据：`/home/ctyun/cb-eval-3machines/EVAL.md` §0（原生 C 参照：8192 B 逐字节
copy 5.986 µs vs libc memcpy 0.102 µs = 59×）、§2.3/§2.4（采用点）、§4.2
（确认 `sa_vec_u8_extend_packed` 为逐字节 store，无 llvm.memcpy）。开工先重读
§0 与 §2/§4  adoption point 清单，确认只有一个采用点。

## 1. 原语发射形态

在 sci 编译面新增一条 SA IR 指令，不是库函数：

- `src/common/instruction.zig`：`InstKind.memcpy`，追加在 `transfer` 之后
  （SAB 按裸字节编码 kind，追加保证既有值不变）。
- 文本语法（语句形，无目的寄存器）：`memcpy <dst>, <src>, <n>`。契约按
  memcpy：从 src 向 dst 精确复制 n 字节，两区不重叠；dst/src 为裸指针值，
  n 为字节数（寄存器或立即数）。
- 前端：`src/flattener/line_classifier_direct.zig` 识别三操作数；
  `src/flattener/emitparsedline.zig` 把三项解析为 reg/imm 操作数；
  `renderwithtokenreplacements.zig` 映射到新 InstKind。
- 验证器：新 `armMemcpy`（`verify_body_arms_alloc_borrow.zig`）对 dst 做
  writeCheck、对 src 做 readCheck，并对 borrow-view 目标做
  locked_read→locked_mut 升级，与 `store` 的处理对齐；不转移所有权。
- **LLVM 路（本段主目标）**：`assign_operand.zig` 把 `.memcpy` 降成
  `COp.memcpy=28`；`emit_llvm_llvmc_shim.c` 增加 `SA_OP_MEMCPY=28`，用
  `LLVMBuildMemCpy(builder, dst_i8*, 1, src_i8*, 1, n_i64)` 直接发射
  **llvm.memcpy intrinsic**（对齐 1，按字节数整块复制）。不是 libc 调用，
  也不是逐字节 store 循环。
- **asm 路（同段顺带覆盖）**：`src/emit_x86/mod.zig` 识别 `memcpy dst, src, n`，
  用 rdi/rsi/rcx 装载三个操作数后发射一条 `cld; rep movsb`。已用
  `sa build-asm` 探针确认输出含 `rep movsb`，不再有 `unsupported line`。
- 其余后端（C / JS / wasm / interp）：仅为让穷尽 switch 通过编译而登记
  （JS `trackWidths` 视为无目的寄存器的 store 类），**未实现实际拷贝**；
  本段覆盖范围为 LLVM + asm 两路，其它后端不在本段范围，显式登记。

## 2. slaredis 采用点

唯一采用点：slaredis `src/server.sla:168` 的 socket 读追加

```
conns[i].inbuf = sa_vec_u8_extend_packed(ib, bp, nread);
```

该函数位于公共 sa_std `sa_std/collections/vec/vec_packed.sla`。原先在
`VEC_RESERVE_GROW` / `VEC_SET_LEN` 之后用 `while i<n { PTR_BYTE_AT; PTR_BYTE_ADD;
PTR_WRITE_U8 }` 逐字节填充新增区间；现改为

```
let dptr: ptr = PTR_BYTE_ADD(buf, base);
PTR_MEMCPY_BLOCK(dptr, src, n);
```

`PTR_MEMCPY_BLOCK` 定义在 `sa_std/core/ptr/ptr.sa`，展开为上面的 `memcpy`
指令。只改这一个拷贝点；VEC_RESERVE_GROW、长度语义、返回值、slaredis 自身
的 SLA 源码/命令/RESP/AOF/调度逻辑全部未动。已有的 `PTR_COPY_BYTES` →
`@sa_mem_copy` 标量循环仍服务其它调用点，未改（避免扩大采用面）。

## 3. 两仓提交号

| 仓 | 分支 | 实现/记录提交 |
| --- | --- | --- |
| sci | `memcpy-prim` | `7cc24484994c21a23838b83c36fff28d3df54d92`（编译器 + sa_std 采用点） |
| slaredis | `memcpy-adopt` | `8eba390e4873a00a5fccd600b46780e6305a4b45`（采用记录 `docs/RESULT-memcpy-adopt.md`） |

本 RESULT 文件位于 sci `memcpy-prim` 上紧随实现提交的独立提交。

## 4. 构建与环境口径

- HOME `/home/ctyun/cb-perf-home`；SLA 插件只装在该 HOME，共享装机未动。
- 清缓存六处：slaredis `.sla-cache`、`slaredis/src/.sa_cache`、
  cb-perf-home `.sa_cache`、cb-perf-home `.cache/zig`、
  cb-perf-home `__pycache__`、sci 树 `.sa_cache`；并导出
  `SLA_NO_FRESHNESS_CACHE=1`。
- 基线/`sa-pre-memcpy` + 未改 sa_std；改后 = `memcpy-prim` 编出的 `sa` +
  改后 sa_std；两版同一个 SLA 插件二进制（同一 host）。
- 插件对 `.sla` 标准库解析优先读编译期写入的 std 路径，环境变量
  `SA_STD_DIR`/`SLA_STD_DIR`/`SCI_ROOT` 均不覆盖（strace 证实仍读
  `/media/vdb/sa_all/sci/sa_std`）。改后构建在 slaredis 项目根临时加
  `sa_std → memcpy-prim/sa_std` 软链，构建完成即删除，未提交、未碰共享树。

## 5. 同窗数字

### 5.1 vec_packed 操作级微基准（交错 A/B，3 对）

`bench.sla`：10000 次 `sa_vec_u8_extend_packed(v, sp, 8192)`，共 81,920,000 B；
同一 harness、基线/改后 back-to-back、shell wall time。脚本与两份二进制留在
`/home/ctyun/cb-perf-home/memcpy-micro/`。

| rep | 基线 s | 改后 s |
| --- | --- | --- |
| 1 | 0.37 | 0.08 |
| 2 | 0.36 | 0.08 |
| 3 | 0.40 | 0.09 |
| 中位 | **0.37** | **0.08** |

中位比值 **4.6×**（基线 ≈37 µs/op ≈4.5 ns/B；改后 ≈8 µs/op ≈1.0 ns/B；
含 Vec 增长/长度维护成本，非纯拷贝）。生成物核对：基线 `bench.sa` 中
`PTR_MEMCPY_BLOCK`/`memcpy` 标记 0 处，改后 2 处。

EVAL.md 的 57–59× 是原生 C **纯拷贝**参照，与本段含 Vec 增长开销的 SLA
操作级数字不同量纲，不做直比；本段不声称复现 57×。

### 5.2 slaredis c50 GET/SET（交错 A/B，5 对）

`/home/ctyun/cb-perf-home/bench_c50.py`，50 客户端、P=16、每轮 100000 ops、
端口 16431、每对基线→改后紧邻、同一 harness。原始逐轮数据在
`memcpy-pair5/paired.txt`（另有一窗 3 对在 `memcpy-pair/paired.txt`，两窗
分列不混排）。测量窗 load 5.12/5.00/4.14，盒上有别线 `zig build
-Doptimize=ReleaseFast` 在跑。

| 场景 | 基线中位 ops/s | 改后中位 ops/s | 基线 p99 ms | 改后 p99 ms |
| --- | --- | --- | --- | --- |
| SET c50 | 111,192 | 117,215 | 1.370 | 1.389 |
| GET c50 | 113,022 | 117,211 | 1.330 | 1.276 |

**诚实口径**：单轮 rps 在 104k–126k 之间摆动（±10%），大于中位差
（SET +5.4%、GET +3.7%），端到端提速**未测出显著增益**；p99 一侧略差、
一侧略好，判中性。3 对窗的中位为 SET +0.5%、GET +1.3%，同样在噪声内。
不做「端到端 +5%」类的结论。已测出的是操作级 4.6×。

### 5.3 RESP 逐字节一致

同一命令序列（含 inline、pipeline、错误回复）分别抓 713 B 原始回复：
`cmp` 无差异，`RESP_IDENTICAL yes`。

### 5.4 测试失败名字集逐名比对

两套完整 `tests/run_acceptance.sh`：两侧均 215 行 PASS、
`ACCEPTANCE ALL PASS`。按 FAIL 行提取失败名字集：基线 0 个、改后 0 个，
`diff -u` 无差异 → `FAILNAMES_IDENTICAL yes`。不是只看计数。

## 6. 撞墙与限制登记

- 最初把新宏命名成已有的 `PTR_COPY_BYTES`，构建报 `DuplicateDef`（ptr.sa:308
  已有同名 face → `@sa_mem_copy` 标量循环）；改用 `PTR_MEMCPY_BLOCK` 后
  消除，未改既有宏。
- SLA 前端插件对 `.sla` 标准库走自己的编译期 std 路径，环境变量不覆盖；
  用项目内临时软链解决，未改插件仓、未动共享安装。
- asm 路已覆盖；C/JS/wasm/interp 后端仅登记未实现，不属本段覆盖。
- 端到端 c50 无显著增益按 48 段口径照实登记，未用跨窗数字凑结论。
