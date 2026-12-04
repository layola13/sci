# 任务 53 — SA 重叠安全整块拷贝原语 memmove（内存原语第三段，形态照 seg-50）

分支：sci `memmove-prim`。**开工时 memset 段尚未落地**：仓库里没有
`RESULT-MEMSET.md`，也没有 `memset-prim` 分支（本地分支只有 `memcpy-prim`
`b160abb4`、`asm-host` `90c6bb6a`、`asm-exp`、`sa2`、`file-lint`）。
按任务给定的回退口径，本分支自 `memcpy-prim` 头 **`b160abb4`** 开出。
两仓均为本地提交，未 push。

## 1. 原语发射形态（与 seg-50 memcpy 对齐）

- `src/common/instruction.zig`：新增 `InstKind.memmove`，追加在 `memcpy`
  之后（SAB 按裸字节编码 kind，追加保证既有值不变）。
- 文本语法（语句形、无目的寄存器）：`memmove <dst>, <src>, <n>`。语义 =
  先把 src 的 n 字节全部读出到临时缓冲再写入 dst，即 C memmove 契约；
  dst/src 为裸指针值，n 为字节数（寄存器或立即数）。与 memcpy 的
  "禁止重叠且不检测" 契约不同，本原语**允许重叠**并给出正确结果。
- 前端：`src/flattener/line_classifier_direct.zig` 识别三操作数；
  `emitparsedline.zig` 把三项解析为 reg/imm 操作数（与 memcpy 共用分支）；
  `renderwithtokenreplacements.zig` 映射到新 InstKind；
  `line_classifier.zig` 登记 `InstructionForm.memmove`。
- 验证器：`src/verifier/verify_body_arms_alloc_borrow.zig` 新增
  `armMemmove`（`verify_body.zig` 派发、`collect_metadata.zig` 登记）。
  效果与 `armMemcpy` 完全一致：dst `writeCheck`、src `readCheck`、
  借用视图目标 `locked_read→locked_mut` 升级；**不转移所有权**。
  重叠安全是代码生成责任（先读后写），不是借用状态责任，故直接委托
  `armMemcpy`，没有另起一套状态规则。
- **LLVM 路（本段目标之一）**：`assign_operand.zig` 把 `.memmove` 降成
  `COp.memmove=29`；`sa_llvmc_free.zig` 同步枚举；
  `emit_llvm_llvmc_shim.c` 增加 `SA_OP_MEMMOVE=29`，用
  `LLVMBuildMemMove(builder, dst_i8*, 1, src_i8*, 1, n_i64)` 直接发射
  **llvm.memmove intrinsic**（对齐 1、按字节数整块复制），不是 libc 调用、
  不是逐字节循环。
- **asm 路（本段目标之一）**：`src/emit_x86/mod.zig` 识别
  `memmove dst, src, n`，rdi/rsi/rcx 装载三个操作数后发射方向感知块：
  - 入口先 `cld`，保证任何出口 DF=0（含 n=0 早退）；
  - `n==0` 直接跳到出口；
  - `rax = dst-src`（无符号）；`jbe` 覆盖 `dst<=src`（含完全相同、
    以及无符号下溢的 dst<src）走正向；
  - `dst>src` 时再比 `n <= dst-src`，成立即不重叠，仍走正向；
  - 仅 `dst>src 且 dst<src+n`（重叠上移）走反向：把 rdi/rsi 先改成
    各自区域的**末字节** `dst+n-1 / src+n-1`，再 `std; rep movsb; cld`。
    注意 x86 在 DF=1 时是"先搬字节、后自减"，若仍指向首字节实际是按
    低→高顺序复制；必须指向末字节才是真正的高→低（本段实测撞到并修正，
    见 §6）。
  - 标签用 `func.mmv_seq` 序号发号，同函数多条 memmove 不冲突。
- **其余后端（C / JS / wasm / interp）**：仅为让穷尽 switch 通过编译而登记
  （JS `trackWidths` 视为无目的寄存器的 store 类），**未实现实际拷贝**；
  本段覆盖 LLVM + asm 两路，显式登记，不声称其它后端可用。

## 2. 采用点普查与选择

开工普查 `sa_std` collections 全部搬移实现（结论即本 RESULT）：

| 候选点 | 位置 | 方向/形态 | 是否选 |
| --- | --- | --- | --- |
| `VEC_TRY_INSERT_WITHIN_CAPACITY` 搬移循环 | `sa_std/collections/vec/vec.sa:4057` | 逐元素 u64 上移：`(pos-1)→pos`，dst>src 且重叠 | **选中** |
| `VEC_TRY_INSERT_FROM_SLICE_WITHIN_CAPACITY` | `vec.sa:4230` | 同上，另带 slice 源 | 否（同类、复用上面宏） |
| `VEC_TRY_INSERT_N_WITHIN_CAPACITY` | `vec.sa:4141` | 逐次调 insert | 否（间接） |
| `VEC_TRY_SPLICE_WITHIN_CAPACITY_U64` 搬移段 | `vec.sa:5364` | 按 `repl_len` 间隔上移 | 否（含额外间隙语义，面更大） |
| `@sa_vec_try_remove` 搬移循环 | `sa_std/alloc/vec.sa:897`（由 `vec.sa:5494` 的 `VEC_TRY_REMOVE` 调用） | 下移 dst<src 重叠 | 否（`@export` 运行时函数，不在 collections 宏面） |
| `sa_vec_u8_extend_packed` | `vec_packed.sla:158` | 追加非重叠 | 否（seg-50 已用 `PTR_MEMCPY_BLOCK` 采用） |
| vec_packed 其它 extend / vec_deque grow | `vec_packed.sla:203/228`、`vec_deque.sa:144` | 逐字节宽度转换 / rehash 非重叠 | 否（非重叠、语义不同） |

**采用结论**：只改 `VEC_TRY_INSERT_WITHIN_CAPACITY` 一处。原逐元素循环
（pos 从 len 递减到 index+1，把 `buf[pos-1]` 搬到 `buf[pos]`）整体替换为：

```
src = buf + index*elem_size
dst = buf + (index+1)*elem_size
n   = (len-index)*elem_size
PTR_MEMMOVE_BLOCK(dst, src, n)
```

`n` 恰好是 original 循环搬移的元素数；`index==len`（尾部追加）时 `n=0`，
无需额外分支；`has_room` 检查保证 `buf[len+1]` 在容量内。dst 比 src 高
一个元素宽，`n>elem_size` 即重叠 —— 正是 memmove 契约。
`PTR_MEMMOVE_BLOCK` 定义在 `sa_std/core/ptr/ptr.sa`（`vec.sa` 经
`../../ptr.sa` 兼容 shim 可见）。长度维护、`VEC_RESERVE_GROW`、返回值、
其它宏与调用方全部未动；seg-50 的 `PTR_MEMCPY_BLOCK` / `PTR_COPY_BYTES`
未改。

## 3. 提交号

| 仓 | 分支 | 来源/提交 |
| --- | --- | --- |
| sci | `memmove-prim` | 自 `b160abb4`（memcpy-prim 头，因 memset 未落地）开出；提交号见下方 RESULT 提交 |

本 RESULT 文件与实现同在 `memmove-prim`，紧随实现提交。不推远端，等主会话复核。

## 4. 构建与环境口径

- HOME `/home/ctyun/cb-perf-home`；构建/装机一律 `env -u SA_PLUGIN_DEV`。
- 清缓存六处口径照 seg-50：slaredis `.sla-cache`、`slaredis/src/.sa_cache`、
  cb-perf-home `.sa_cache`、cb-perf-home `.cache/zig`、cb-perf-home
  `__pycache__`、sci 树 `.sa_cache`；本轮另有第七面 verdict 缓存
  `~/.cache/sa/std-flatten/v1/verdicts`（见 reference 记忆，不清会假阴性）。
  实际存在并被清的是 cb-perf-home `.cache/zig` 与 verdict 目录；其余五处
  开工时本就不存在。构建导出 `SLA_NO_FRESHNESS_CACHE=1`。
- 名集基线用 `git worktree add /tmp/sci-memmove-baseline b160abb4` 的干净树，
  改后为本工作树；两侧同一 HOME、同一 zig 0.17.1、同一 `zig build test` 步骤，
  串行跑（盒上 g32 全量第二轮仍在跑，按 #28844 单重活口径已在 beacon relay
  inbox 报备，未并行扫语料）。
- emitter 用源码自构：`zig build-exe asm_emit_cli.zig -O ReleaseFast
  -femit-bin=/home/ctyun/cb-perf-home/zz_memmove_emit`，不用共享
  `zig-out/bin/sa build-asm` 的陈旧预编译产物（reference 记忆的漂移陷阱）。

## 5. 验收数字

### 5.1 重叠差分（本段核心）

语料 `experiments/asm_exp/programs/p_memmove_overlap.sa`：同一 64 B 缓冲，
每次 `prep` 成 `buf[i]=i`，跑六组构形后各自原样 dump 64 B：

| 构形 | dst | src | n |
| --- | ---: | ---: | ---: |
| dst<src 重叠 | 8 | 12 | 16 |
| dst>src 重叠（核心回归） | 12 | 8 | 16 |
| 完全相同 | 8 | 8 | 16 |
| 不重叠 | 32 | 8 | 16 |
| n=0 | 8 | 32 | 0 |
| n=1 | 16 | 8 | 1 |

Oracle 为 Python 逐字节临时缓冲：`tmp=bytes(buf[src:src+n]); buf[dst:dst+n]=tmp`。
harness `experiments/asm_exp/verify_memmove.py` 对两路输出逐字节比对：

- **LLVM 路（`llvm.memmove`）：6/6 构形逐字节一致。**
- **asm 路（方向感知 rep movsb）：6/6 构形逐字节一致。**

（初版 asm 反向分支曾把 rdi/rsi 指向首字节，dst>src 重叠一组失败；
修正为末字节后两路全过，见 §6。）

DF 纪律：发射的 asm 块每个出口路径都含 `cld`（入口无条件 `cld` +
反向分支 `std; rep movsb; cld`），出指令后 DF=0；n=0 早退路径同样已 cld。
同函数多条 memmove 用 `mmv_seq` 独立标签，互不串扰。

### 5.2 操作级微基准（不重叠 memmove vs memcpy）

`experiments/asm_exp/bench_memmove_pair.py`：两份仅差一条指令的 SA 程序，
LLVM 路、同一 harness、20000 次 × 8192 B 非重叠整块拷贝，交错 A/B 5 对，
shell wall time（末尾 `load dst+0` 消费结果，避免 intrinsic 被 DCE）。

| rep | memcpy s | memmove s |
| --- | ---: | ---: |
| 1 | 0.0041 | 0.0037 |
| 2 | 0.0040 | 0.0041 |
| 3 | 0.0036 | 0.0035 |
| 4 | 0.0043 | 0.0033 |
| 5 | 0.0032 | 0.0036 |
| 中位 | **0.0040** | **0.0036** |

中位比值 memmove/memcpy = **0.894**，**同量级**（约 0.82–1.03×区间内摆动，
无数量级差）。早先一轮 3 对里 memcpy rep2 出现 0.0705 s 离群值（盒上并发
重活抖动），改用 5 对取中位后该离群值不影响结论；此处照实登记。

### 5.3 zig build test 失败名字集

（待两轮跑完填入，`FAILNAMES_IDENTICAL` 逐名比对。）

### 5.4 采用点回归

`sa test tests/unit_framework/std_vec_macro_surface.sa`（LLVM 路）：
**45 passed; 0 failed; 0 skipped**，含 `vec insert within capacity aliases`、
`vec insert_n within capacity aliases`、`vec try_set_len aliases` 等全部
走改后 `VEC_TRY_INSERT_WITHIN_CAPACITY` 的测试；采用点语义等价得到验证。

## 6. 撞墙与限制登记

- **asm 反向方向语义**：在 DF=1 时 `rep movsb` 先搬字节后自减指针，若把
  rdi/rsi 指向区域首字节，实际复制顺序是低地址→高地址，dst>src 重叠仍会
  被踩坏（差分实测 case 2 失败）。修正为先 `addq n, rdi/rsi; decq` 指向末
  字节，再 `std; rep movsb; cld`。该 bug 由 §5.1 的逐字节 oracle 直接抓出，
  不是靠看退出码。
- memmove 名与 ptr.sa 既有 `PTR_COPY_BYTES`/`@sa_mem_copy` 标量循环面、
  以及 emit_c 的 `Binding.tag.memcpy`（libc 绑定，与本指令枚举无关）均不冲突。
- C/JS/wasm/interp 后端仅登记未实现，不属本段覆盖，显式登记如上。
- **采用点的 asm 覆盖口径（诚实登记）**：`memmove` 指令本体的 asm 发射已由
  §5.1 的直接语料在两路验证；采用点位于 `sa_std` 导入宏 `EXPAND` 里，而
  本机 `sa build-asm` / standalone emitter 对导入 sa_std 宏的 `EXPAND` 展开
  本就不产生指令（预存限制，与本次改动无关：用 `std_vec_macro_surface.sa`
  实测 emitted asm 里 `EXPAND VEC_*` 全被丢弃、`rep movsb` 0 处；把同一个
  `memmove` 写成源内本地宏则正常发射 2 处 rep movsb）。因此采用点只在
  LLVM 路（flattener 展开）实际跑过并通过 45 项测试，不声称 asm 路已覆盖
  该采用点。
- 端到端（如 slaredis c50）本段未测：采用点在 sa_std 公共宏面，未在本轮
  接 slaredis 压测；按 48 段口径不拿跨窗数字凑结论。
