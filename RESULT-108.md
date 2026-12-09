# RESULT-108 — DEF-1012-BORROW-REBIND

分支 `borrowrebind-108`，基线 `f28c8085925551b474cb017a68cb4c44988c2252`。

## 1. 根因定位（文件与记账逻辑）

借参重绑后原借参寄存器在出口保持 live，被通用出口扫描当成自有寄存器报错。

| 环节 | 位置 | 记账行为 |
|---|---|---|
| 借参初值 | `src/verifier/verify_body.zig:604-626` | `cap=.borrow` 形参置 `active\|borrow_view\|locked_read`（= `0x13` = 19，`Composite`），并置 `origins[reg]=reg`、`locks[reg]=1` |
| 正常别名路径 | `src/verifier/verify_body_arms_assign_branch.zig:36-65`（`armAssign`） | `use_opts = opts` 直接赋值会调 `consumeSourceValue`，**退役**源借参，所以控制例 M19 通过 |
| 触发路径 | `src/verifier/verify_body_arms_alloc_borrow.zig:94-119`（`armStore`） | `store use_opts+0, opts as ptr` 只经 `readCheck` **读**借参，不消费、不退役。冻结 minim 里该指令出现两次（即 `let use_opts = opts; use_opts = opts;` 的 lowering），`opts` 遂在出口仍为 `0x13` |
| 误报出口 | `src/verifier/clear_borrow_ctx.zig:342-394`（`checkExitLeaks`） | 出口扫描只豁免 const data、ephemeral scalar、raw pointer、stack alloc、consumed；自起源（`origins[idx]==idx`）的借参视图未获豁免，落到 `trapReport(.memory_leak, ...)`（原 `:391`，现 `:407`），报 1012 |

借参借用的是调用方数据，本身不持有所有权；出口 live 不构成 `MemoryLeak`，属 sci 校验/出口存活记账误报。S4 源头 `__go_json_v2_s4_m_interface`（`let use_opts = opts; ...; use_opts = &co;`）同形，故验收停在 build 阶段。

## 2. 修复形态

`src/verifier/clear_borrow_ctx.zig:381-396`：在 `checkExitLeaks` 的 `borrow_view` 分支内，沿用既有 const/scalar 豁免之后，新增一条**自起源借参视图**豁免：

```zig
if (origin != null and origin.? == @as(u32, @intCast(idx))) continue;
```

判据即 `verify_body.zig:624` 为借参写入的 `origins[reg]=reg`（自起源）。效果：已重绑、仍 live 的借参不再进入 `MemoryLeak` 候选。

红线保持：自有寄存器（heap `alloc`、move 形参、`&x` 产生的以自有值为 origin 的借用视图等）origin 非自身，仍留在出口扫描中，出口 live 仍 trap 1012。修复只在校验记账侧，未在生成侧或语料侧避让形状。

新增测试（同轮给出）：
- `src/verifier/tests_cfg_integrity_pbt_keeps_matching_b.zig`：正例 `DEF-1012 reborrow of a borrow param into a local is not a memory leak`（修复前 trap 1012，修复后 ok）；负例 `DEF-1012 negative: owned alloc live at exit still traps with rebound borrow param`（同函数内自有 `leak_0` 出口 live 仍 trap）。
- `tests/cli_smoke/std_demos.zig`：正例 `DEF-1012 reborrow of a borrow param into a local verifies clean`；负例 `DEF-1012 negative: owned alloc live at exit still traps`。

## 3. minim 与负例路径

- **SA 文本级 minim（冻入树）**：`demos/support/borrow_rebind_reassign.sa`。由冻结 `.gsa` 原件逐条 lowering 得到，形状逐项一致（1012 / register `opts` / `Composite` / `actual_mask 19` / live at exit）。文件头注记 `.gsa` 原件路径与 sha256：
  `/media/vdb/xiaohuoche/s4-1012-dingceng/probe/minim_1012_rebind_reassign.gsa`
  （35 行，sha256 `c03aca2451c33fe7cb820c9fb6cf6f08cdb7411c7bb0fd87a9cf1f0c3f10e48b`）。
- **真泄漏负例**：`demos/support/memory_leak.sa`（自有 `alloc` 出口 live，`state Active`，`actual_mask 1`）。

双边实测（为避开跨二进制共享的 verdict cache，正例用未缓存过的新指令流 `/tmp/cb108_proof.sa` 作双边对照）：

```
# fail-before（基线二进制 zig-out/bin/sa，mtime 14:01，早于改动）
$ sa check /tmp/cb108_proof.sa
error[MemoryLeak]: live registers remain at function exit
  in function @sla__mini_m(&opts: ptr) -> i64:
  register: opts   state: Composite
{"trap":"MemoryLeak","trap_code":1012,...,"register":"opts",...,"actual_mask":19,"actual_mask_name":"Composite",...,"message":"live registers remain at function exit"}
RC=1
$ sa build-exe /tmp/cb108_proof.sa -o /tmp/cb108_base.bin --no-incremental
RC=1  # 同一 1012

# pass-after（修复二进制 /tmp/zig-out-108/bin/sa）
$ sa check /tmp/cb108_proof.sa
check ok: instructions=10 compile_tokens=22 verdict_cache=miss
RC=0
$ sa build-exe demos/support/borrow_rebind_reassign.sa -o /tmp/cb108_minim.bin --no-incremental
RC=0
$ /tmp/cb108_minim.bin
MINIM-1012 OK

# 负例（修复二进制，同轮）
$ sa check demos/support/memory_leak.sa
error[MemoryLeak]: live registers remain at function exit
  in function @main() -> i32:  register: value  state: Active
{"trap":"MemoryLeak","trap_code":1012,...,"register":"value",...,"actual_mask":1,...}
RC=1
```

## 4. 全量 `zig build test --summary all`（清缓存真跑）

已跑（主会话代跑，2026-12-09）：driver run_108_suite.sh，清 .zig-cache/zig-out + 刷新 sa-std-static 后 zig build test --summary all 真跑，日志 /media/vdb/muse/uf-108.log。Build Summary：77/84 steps succeeded（6 failed）；571/581 tests passed（4 skipped，6 failed）；TEST EXIT=1——本套件在基线即红，按失败名集判读。

名集结论：unit-framework END 错误文件集 45 名 = 40425 基线 24 名 + 21 个 error-layout 宏面名（std_char_error_layout、std_error_macro_surface、std_mpsc_*、std_net_error_*、std_sync_poison_* 等）。21 名已逐个 A/B 对版：用 pristine f28c8085 二进制（s4-25027/sci-f28c8085/zig-out/bin/sa）与本修复二进制在同一树跑 sa test，21/21 两边 rc 均为 1——基底 f28c8085 上的存量失败，非本修复引入。其余失败步（wasm/js matrix、std_smoke_core、c_abi、wasm32 ptr slot）均在本修复未触碰的面（本修复仅改 verifier 的 clear_borrow_ctx）；driver 日志另记 wasm32-wasi libsa_std.a 缺失、跳过 wasm 预热。
