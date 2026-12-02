# SA2 第 18 段结果：展开器产品化第一步（.sa2 导入解析编译进管线）

分支 `sa2`，起点 `213b5ddd`，本地提交，未 push。只做产品化第一步：展开器
从实验原型升为正式组件；`@import` 路径认识 `.sa2`；缓存与失败行为可验收。
按既定次序，利用率攻坚已到语料天花板，`EXPAND` / `memory_addr` 两类构造
是否覆盖仍待用户裁决，本段不碰。

## 1. 做了什么

1. **展开器正式组件**：`src/sa2/expand.zig`（实现，68 项内联测试随行）、
   `src/sa2.zig`（facade）、`src/sa2/import_cache.zig`（导入期缓存与报错）、
   `src/lib.zig` 的 `pub const sa2`。公开 `expander_version` / `Diag` /
   `Expansion` / `expandSource`；CLI `main` 与导入钩子共用同一核心。
   原 `experiments/sa2/expand.zig` 降为 6 行 back-compat shim，六份验收脚本
   改为直接编译 `$ROOT/src/sa2/expand.zig`。
2. **`.sa2` 导入**：新钩子放在 `materializeImportedSource` 一处，按已解析
   entry_path 后缀判定；不新增/修改 resolver 扩展名表，不改 `src/cli`，
   不改直接 `.sai` / `.sa` 路径。设计 §45–48 记录组件位置、钩子点、缓存键与
   失效、失败时响亮报错的形态。

## 2. src/cli 与导入解析核心改动逐处列明

**`src/cli/` 下零改动。** 导入解析核心（`src/pkg/resolver.zig`、
`src/module_resolver/*`、`src/module_loader/*`、`src/flattener/expandimportsinto.zig`、
`src/flattener/importexpansion.zig`、`src/flattener/appendexpandedimportcachehit.zig`）
**零改动**。全部新增/修改限于下列 5 个文件：

| 文件 | 性质 | 改动 |
| --- | --- | --- |
| `src/sa2/expand.zig` | 新增（正式组件） | 由 `experiments/sa2/expand.zig` 提升；加 `expander_version = "sa2-expand-v1"`、`Diag`、`Expansion`、`expandSource`；`main` 与 `expandForTest` 改调该核心；内部自开 arena 以避免编译器调用方的泄漏。展开规则与 68 项测试断言一字未改。 |
| `src/sa2/import_cache.zig` | 新增 | 缓存键、读写、`[SA2]` trace、响亮失败。[SA2] 日志只在 `SA2_TRACE_IMPORTS` / `SAASM_TRACE_IMPORTS` 打开时输出。 |
| `src/sa2.zig` | 新增 | facade，re-export 四个公开符号 + 导入 API。 |
| `src/flattener/injectimportedfile.zig` | 修改（唯一导入钩子） | ① 第 29 行加 `const sa2 = @import("../sa2.zig")`；② 新增私有 `replaceResolvedSource`（替换已解析源缓冲，正确释放 mmap/owned）；③ `materializeImportedSource` 开头加 `if (sa2.isSa2Import(result.entry_path))` 分支，其余代码与原来等价（`resolved` 改为等价的 `var result`）。`.sa`/`.sai`/`.sal` 不进分支，返回原字节。 |
| `src/lib.zig` | 修改 | 第 15 行加一行 `pub const sa2 = @import("sa2.zig")`。 |

`experiments/sa2/`：6 份 `accept*.sh` 各改一行编译源路径；`expand.zig` 换为
shim；`SA2-DESIGN.md` 追加 §45–48；新增 `prod1/` 验收例。

## 3. 验收证据

- 展开器单测：`zig test src/sa2/expand.zig` → **68/68**（原型基线 68/68，不退化）。
- 八期脚本：`accept.sh 7/7`、`accept_s2.sh 11/11`、`accept_expr.sh 8/8`、
  `accept_ternary.sh 8/8`、`accept_bitwise.sh 6/6`、`accept_unsigned.sh 7/7`，
  `harden1/check.sh` 与 `harden2/check.sh` 均正常结束（8 期计数 7/11/8/8/6/7/6/7 不变）。
- `experiments/sa2/prod1/accept.sh` → **5/5**：
  - `manual/mod.sa` 与 `expand(mod.sa2)` 逐字节相同；
  - `sa build-exe main.sa` 与 `sa build-exe manual/main.sa` 编译并运行，
    exit=20、stdout 均为 `SA2-OK 20`，逐字节相同；
  - 首次编译 `cache MISS`，第二遍 `cache HIT` 且缓存文件 `stat %y` 不变
    （证据在 `prod1/out/cache-hit.log` 与 `prod1/out/sa2-cache/`）；
  - 负例 `bad/bad.sa2:6` 的浮点边界打印
    `[SA2] expansion FAILED ...:6: expression error (float/unknown form is a boundary) (FloatOutOfScope)`，
    build 非 0 退出，失败不产生缓存项。
- sci 相关回归：`zig build decl-target-smoke`、`pkg-core-test`、
  `lib-root-smoke`、`cli-host-basic` 均 rc=0；`zig build` 全量构建 rc=0。
  完整 `zig build test` 未跑完：其中的 js-matrix 在既有 demo
  `demos/rosetta/253_contract_callback_registration/main.sa` 上报
  `MemoryLeak`（与 .sa2 / 导入路径无关，文件未改），且整体超过 10 分钟
  执行上限；本段不使用全量扫描口径。

## 4. 边界与未做

- `EXPAND` 宏调用与 `memory_addr` 表达式是否算覆盖，仍等用户裁决；本段不碰。
- 展开规则一个字未改，铁规（无类型推导 / 无闭包 / 无字符串糖 / 无新语义）照旧。
- 缓存写失败只退化为重展开；`expander_version` 必须由改动展开逻辑的人同步提升，
  否则旧缓存会被复用（§47 已写明）。
- 负例的编译器通用诊断 JSON 里 `suggested_alternatives` 有既有的乱码串；
  真正可读的诊断是 `[SA2] expansion FAILED ...` 那一行，属既有诊断缺陷，
  不在本段修改范围。

## 5. 工作区状态

按要求未触碰 `experiments/asm_exp/RESULT_ALL_DEMOS.md`（既有未提交修改）
与 `experiments/sa2/bloat_survey.py`（既有未跟踪文件）；两者均未进入本次提交。
