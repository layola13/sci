# 51e 官方 lint：源文件行数扫描

分支：SLA 插件仓 `file-lint`（自 `22a288d3` 开出，本地提交
`702884107d51f956d985c0a8f1c23cf0b7d09a9e`）；sci 仓 `file-lint`
（自 `b160abb4de4c11c3652c3cde47ee06ac7c911549` 开出，本 RESULT 文件；
`sci` 的 `file-lint` 已推到本机共享仓 `/media/vdb/sa_all/sci`，本地提交
`f039ae25`）。用户 2026-12-04 16:33 亲定口径。

## 1. 与 51d 的分工 / 最终形态

- 51d 管单函数规模：宏展开后计数、编译期守卫。本段**独立官方 lint**，只扫
  源文件本身的物理行数，**不扫宏展开**，与 51d 不共用计数、不进编译必经路径。
- 最终 CLI 形态（与插件既有风格一致）：
  `sa sla lint <file-or-dir>... [--strict] [--max-lines <N>]`
  - 本地 CLI 等价写法：`sla lint <file-or-dir>...` 或
    `sla sla lint <file-or-dir>...`（两者走同一个 `runSlaCommandImpl` 派发）。
  - `<file-or-dir>` 可重复；目录递归收集源文件；`--max-lines=N` 等价写法也接受。
  - `-h/--help` 出本命令帮助；未知选项响亮报错并返回 1。
- 对象：`.sla` 类源文件，即 `.sla` / `.sai` / `.sal` 三种后缀；每个目标文件
  **连同其 `@import` 闭包**逐个文件各自判，**不合并计数**。闭包解析复用插件既有
  `plugin_imports`（相对路径、`sa_std/`、`sla_std/`、`plugin/`、workspace 包、
  glob、`@import "..."`），按真实路径去重；未解析的 import 记为 note 并在结尾
  汇总，不静默吞掉。目录递归跳过 `.git/.zig-cache/.sla-cache/.sa_cache/zig-out/
  __pycache__/node_modules/.cache`。
- 口径：**源文件物理行数**（`\n` 计数；非空且末行无 `\n` 时末行计入）。
  读原始源文件，不调用 `decl_materialize` / `source_expand` / parser / 宏展开，
  不产生也不读 SAB。

## 2. 规则与诊断

- 默认阈值 10000 行。单文件 > 阈值：默认出**严重警告**
  `SLA File Lint Severe Warning: <path>: <N> lines exceeds per-file limit <M>`，
  lint 仍返回 0。
- `--strict`：`SLA File Lint Severe Warning` 同文升级为拒绝，诊断含**文件名、
  实际行数、上限**，返回码非 0。严格报错**只在 lint 语境**（显式 `--strict`）；
  编译必经路径完全未改，默认编译不受影响。
- `--max-lines <N>` / `--max-lines=<N>` 自定义阈值，参数形态与插件既有
  `--test-backend X` / `--test-backend=X`、`--package X` / `--package=X` 一致。
  - 非法规格（非数字、零、缺值、空串、溢出）响亮报错
    `SLA File Lint Error: invalid --max-lines value '...' (expected a positive decimal integer)`
    + usage，返回 1。
  - 非默认阈值生效时向 stderr 留痕
    `SLA File Lint: custom --max-lines=<N> in effect (default 10000)`。
- 编译隔离核对：`sla check <正常的 .sla 文件>` 在改后仍返回 0（`check_rc=0`），
  默认编译未被 lint 拦截。SAB 路径、编译器前端、validator 均未改。

## 3. fail-before / pass-after

- fail-before（lint 上线前，master 二进制
  `/home/ctyun/sa_all/sa_plugin_sla/zig-out/bin/sla` @ `22a288d3`）：
  - `sla sla lint /tmp/nonexistent.sla` → `Unknown sla command: lint`，rc=1；
  - `sla lint /tmp/nonexistent.sla` → rc=1（顶层命令表无 `lint`）。
- pass-after（`file-lint` 二进制）：见下节三件，`rc=0 / 0 / 1` 按预期。

## 4. minim 三件验收

脚本：`sa_plugin_sla-filelint/tools/accept_file_lint.sh`（10 项断言全 PASS，
`FILE-LINT ACCEPT: pass=10 fail=0`）。用例在 `/tmp` 生成，文件行数用 `wc -l` 核对。

| # | 输入 | 模式 | 期望 | 实测 |
| --- | --- | --- | --- | --- |
| 1 | 9990 行 `.sla` | 默认 | 过、无诊断 | rc=0，stderr 空，`scanned 1 file(s); 0 over-limit` |
| 2 | 10010 行 `.sla` | 默认 | 严重警告且过 | rc=0，stderr 含 `Severe Warning: <path>: 10010 lines exceeds per-file limit 10000` |
| 3 | 10010 行 `.sla` | `--strict` | 拒绝 | rc=1，stderr 同文含文件名 + 10010 + 10000 |

附加两项：`--max-lines abc` 响亮报错 rc=1；`--max-lines 10001` 在 10010 行文件上
rc=0 且 stderr 留痕 `custom --max-lines=10001 in effect (default 10000)`。

## 5. 现有语料全扫（超限名单）

串行单进程、每仓一次调用，`ulimit -v 8000000` 护栏。用改后插件的官方 lint 入口扫。

| 语料 | 调用 | 扫描文件数 | 超限文件数 | 墙钟 / RSS |
| --- | --- | --- | --- | --- |
| SLA 插件仓 | `sla lint demos tests sla_std tools known_defects probes_local` | 2589（2458 源文件 + 131 闭包引入） | **0** | 1.82 s / 24 MB |
| sci 仓 | `sla lint sa_std demos tests examples experiments src` | 656 | **0** | 0.41 s / 15 MB |
| 合计 | — | **3245** | **0** | — |

**超限文件名单：空。** 无存量超限文件需要报主会话豁免，未做任何豁免。

插件仓 3 条未解析 import note（已逐条留在扫描 stderr，非超限、非失败）：
- `demos/cxu/03_store_session/main.sla: @import "plugin/node/node_extra.sai"`
  （该插件未装在本机 cb-perf-home）；
- `tests/neg_file_not_found_a.sla: @import "sla_std/definitely_missing_zzz.sla"`；
- `tests/neg_file_not_found_b.sla: @import "./missing_local_zzz.sla"`。
后两条是负例夹具，按设计即不可解析。

## 6. 插件单测名集对照

改前（`22a288d3`）、改后（`70288410`）各用同一
`zig build test-batch-build -j1` + 单进程 `SLA_TEST_START=0 SLA_TEST_COUNT=N ./zig-out/test/test`
串行跑全量，按测试名（非序号）逐名比对：

- 名集：396 → 398。新增仅 2 个名：
  `plugin_file_lint.test.countPhysicalLines counts physical lines`、
  `plugin_file_lint.test.sla file lint recognizes only SLA source files`；删去 0 个。
- 失败名集：改前 2 个、改后 2 个，`diff` 按名无差异（仅序号因插入前移 2 位）：
  - `plugin_tests.test.sla sab backend lowers typed vec index directly`
  - `lowering_rules.test.shared result generic inner types`
- **无新增失败名**。两例为改前既存失败，非本段引入。

## 7. 改动清单 / 提交推送状态

SLA 插件仓 `file-lint`（commit `702884107d51f956d985c0a8f1c23cf0b7d09a9e`）：
- 新增 `src/plugin_file_lint.zig`（lint 实现、参数解析、闭包遍历、诊断）；
- 新增 `tools/accept_file_lint.sh`（验收脚本）；
- `src/plugin_cli.zig`（usage/help）、`src/plugin_commands.zig`（`lint` 派发）、
  `src/local_cli.zig`（顶层命令登记）、`sap.json`（help 命令表）各登记新入口。

**推送状态：`file-lint` 分支已推到本机两处共享插件仓；GitHub 远端需主会话代推。**
- 已推：本机 `/home/ctyun/sa_all/sa_plugin_sla` 与 `/home/ctyun/sa_plugin_sla-build`
  的 `file-lint`（均指向 `70288410`；用 pack 预置 `index-pack` 绕行后正常 push）。
- GitHub 阻断：`origin=https://github.com/layola13/sa_plugin_sla` 报
  `fatal: could not read Username for 'https://github.com'`（无凭据/token）；
  SSH `git@github.com:layola13/sa_plugin_sla.git` 报 `Permission denied (publickey)`。
  两种方式均为非交互失败，请主会话用其凭据推到 GitHub。
- 未改共享装机、未改任何凭据文件。

## 8. 限制登记

- 本机 sci 树里的 `sa` 二进制（`zig-out/bin/sa`）在 `HOME=/tmp/sla-lint-home`
  与 `HOME=/home/ctyun/cb-perf-home` 下连既有的 `sa sla check` / `sa sla skills`
  都报 `SA-CLI-013 unknown command`，即**宿主侧 `<frontend> <verb>` 派发在本机
  该构建上整体不可用**，并非本段新增命令的问题。因此 `sa sla lint` 的入口实现
  与行为核对通过同一 `runSlaCommandImpl` 派发的本地 CLI（`sla lint` /
  `sla sla lint`）完成；插件正式安装后即由该派发承接 `sa sla lint`。
- 阈值参数形态按插件既有 `X` / `=X` 双写法实现；51d 段尚未落地到本机工作区，
  未拿到其参数名逐字对照，若主会话要求完全同名请统一改名（实现集中在
  `plugin_file_lint.parseArgs` 一处）。
- 未动 SAB、未动编译必经路径、未动共享 `sa_plugin_sla` 装机（master 上他人
  未提交改动原样保留，本段在独立 clone 上作业）。
