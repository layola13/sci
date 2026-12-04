# DEF-RELHOME-PANIC 修复报告

- 缺陷：相对 HOME 导致 `sa` 进程 panic，rc=134（探针报告见 `/media/vdb/relative-home-panic-probe/RESULT.md`）
- 指派：muse relay id 31572（2026-12-04 ~10:24）；探针接受 relay id 31551
- 分支：sci `fix-relhome-panic`，从 main `51519e9e` 切出
- 工作目录：`/media/vdb/relhome-panic-fix/`
- 状态：修复 + 验收已完成，本地提交已落袋（36e63ca6 + 8e4da54a，见 §7），未 push，等 muse 推（muse 31746：bundle + 谷歌网盘）

## 0. 结论

相对 HOME 不再 panic。32 格验收矩阵：29 格 rc=0，3 格 rc=1 可读错误，0 格 panic，
0 格 rc=134。基线（同一矩阵跑在 `51519e9e` 上）24 格 rc=134 PANIC，MATRIX FAIL。
回归测试新增 5 个，plugin-host-smoke 直接跑：25 passed、1 skipped、0 failed；
基线直接跑：20 passed、1 skipped、0 failed，失败名集合无回退。
Rust 双侧：相对 HOME 下 `check` 解析成功 rc=0；`plugin list` 在 Rust sla 上
无此子命令（结构性差异，非 panic）。

## 1. 根因（探针已定，修复复核一致）

`sci/src/plugins/fetch.zig` 的 `defaultPluginsHome`（Unix 分支）把 `HOME` 原样
`join` 进插件目录，不做 `isAbsolute` 检查、不做 cwd 归一化；而同一文件
`SA_PLUGINS_HOME` 分支（旧 525–528 行）对相对值用 `cwd().realpathAlloc` 归一化，
Windows 分支丢弃非绝对根，未设 `HOME` 的分支回退到 `cwd/.sa_plugins`——
内部不一致。相对 HOME 于是原样流入 `sio.openDirAbsolute`，触发
`std/Io/Dir.zig:489 assert(path.isAbsolute)`，`reached unreachable code`，
进程 rc=134。

崩溃链（探针核实）：`listInstalled`（`remote.zig:100`）→ `sa_io.zig:421`
`sio.openDirAbsolute` → `std/Io/Dir.zig:489` assert → rc=134。
与 sandbox 改动无关：2026-11-30 预编译二进制与 `sa-truthful` 均可复现。

## 2. 改动

`git diff --stat`（相对 `51519e9e`）：6 文件，+36/−7。

| 文件 | 改动 |
|---|---|
| `src/plugins/fetch.zig` +23/−5 | 新增 `resolvePluginsHome`：绝对输入原样用，相对输入对 cwd 归一化，结果恒为绝对路径；`defaultPluginsHome`（HOME 分支）与 `pluginsHome`（`SA_PLUGINS_HOME` 分支，后者旧的内联归一化逻辑被复用替换）均走它 |
| `src/plugins/install.zig` +6/−1 | `installFromPathInternal` 的 `home_path` override（旧 361 行）经 `resolvePluginsHome` 归一化，不再原样流入 `dirExistsAbsolute`/`openDirAbsolute` |
| `src/plugins/util.zig` +4 | `dirExistsAbsolute`：相对路径直接返回 `false`，不进 `openDirAbsolute`（该 assert 是 panic，`catch` 拦不住） |
| `src/cli/compile.zig` +4 | 同上，`dirExistsAbsolute` 的另一份定义同样加相对路径守卫 |
| `src/plugins.zig` +3 | 导出 `resolvePluginsHome`、`dirExistsAbsolute`、`fileExistsAbsolute` |
| `tests/plugin_host_smoke.zig` +3/−1 | 接入新回归测试模块，注释 21 tests → 26 tests |

同形面排查：直接调 `openDirAbsolute` 的调用点已扫过；除上述两处
`dirExistsAbsolute` 外无同形相对路径流入点。不同形的点（如已归一化的
`SA_PLUGINS_HOME`）未动。

新增回归：

- `tests/plugin_host_smoke/relhome_panic.zig`（246 行，5 个测试）：
  `relative HOME resolves to an absolute plugins home`、
  `relative SA_PLUGINS_HOME still resolves absolute`、
  `dirExistsAbsolute returns false for relative paths`、
  `plugin list under a relative HOME succeeds`、
  `install home_path override normalizes relative paths`（真实 `installFromPath`，
  相对 override）。
- `tests/relhome_panic_matrix.sh`（回归矩阵脚本，32 格，见 §3）+
  `tests/relhome_panic_fixture/`（`hello_minim.sla`、`sap.json`、`build.zig`、
  `build.zig.zon`、`src/plugin.zig`，供 install 格用）。
  脚本默认用 `zig-out/bin/sa`，工作目录自建；每格 HOME 预先种入 formal 安装的
  `sla` 插件副本（种子 `/media/vdb/sa-build-exe-matrix/freshhome4/.local/share/sa_plugins/installed`，
  可用 `SA_RELHOME_SEED` 覆盖；种子缺失时 check/build-exe/run 回退为可读
  no-frontend 错误，矩阵仍按通过计）。

## 3. 验收矩阵（32 格）

脚本 `tests/relhome_panic_matrix.sh`，通过条件：无 panic 即通过
（rc=0，或 rc=1 且 stderr 为可读错误、无 panic 文本；rc=134 或 stderr 含 panic
即失败）。HOME 形式：rel1=`relhome`、rel2=`./relhome`、rel3=`../work/relhome`、
relnonexist=`does-not-exist`（不存在的相对目录）、abs=绝对路径、unset=未设。
每格 HOME 均预先种入 `sla` 插件副本。

修复后二进制 `sa-postfix.bin`（117318776 B，2026-12-04 11:04 构建）：
日志 `/media/vdb/relhome-panic-fix/matrix-postfix.log`，末尾
`MATRIX DONE fail=0` / `MATRIX PASS`。

| 命令 | rel1 | rel2 | rel3 | relnonexist | abs | unset |
|---|---|---|---|---|---|---|
| plugin list | 0 | 0 | 0 | 0 | 0 | 0 |
| check | 0 | 0 | 0 | 1 可读错误 | 0 | — |
| build-exe | 0 | 0 | 0 | 1 可读错误 | 0 | — |
| run（输出 hi） | 0 | 0 | 0 | 1 可读错误 | 0 | — |
| plugin install | 0 | 0 | 0 | 0 | 0 | — |
| install 后 list | 0 | 0 | 0 | 0 | 0 | — |
| --version | 0（相对 HOME） | | | | | |

共 32 格：29 格 rc=0，3 格 rc=1。3 格 rc=1 均为不存在相对 HOME 下的
check/build-exe/run，stderr 均为可读错误
`error[SA-LANGUAGE-FRONTEND]: no installed language frontend owns .sla files;
install a language frontend plugin for .sla sources (dev mode: SA_PLUGIN_DEV=1) …`，
无 panic 文本（`matrix-postfix.log` 中 `rc=134` 出现 0 次，`PANIC` 出现 0 次；
注：`grep panic` 命中均为工作目录名 `relhome-panic-fix` 本身）。
不存在目录的 install 格 rc=0：目录由安装流程创建，属正常行为。

install 格输出证据（muse 31746 补记，`matrix-postfix/` 原文）：
- `install-rel1.out`（rc=0）：`/media/vdb/relhome-panic-fix/matrix-postfix/work/relhome/.local/share/sa_plugins/installed/relhome-minim/current`
- `install-list-rel1.out`（rc=0）：首行 `plugin	installed_path`，随后 `relhome-minim	…/installed/relhome-minim/current` 与种子 `sla	…/installed/sla/current`
- `install-relnonexist.out`（rc=0）：`…/work/does-not-exist/.local/share/sa_plugins/installed/relhome-minim/current`
- `install-abs.out`（rc=0）：`…/work/abshome/.local/share/sa_plugins/installed/relhome-minim/current`
另：相对源路径安装（`relsrc-test/install-rel-src2.out`，stderr 为空）同样装出 `relhome-minim/current`，覆盖矩阵未列的安装源形式（首次尝试 `install-rel-src.err` 报 `error: FileNotFound`，第二次成功）。
三项指派缺口（sa run、plugin install、`install.zig` home_path override 相对值）
均已进矩阵/单元测试覆盖，无剩余缺口。

基线二进制 `sa-baseline-51519e9e.bin`（117309816 B，2026-12-04 10:37 构建）：
日志 `/media/vdb/relhome-panic-fix/matrix-baseline2.log`，末尾 `MATRIX FAIL`，
fail=1。32 格中 24 格 rc=134 PANIC（全部相对 HOME 格：list/check/build-exe/
run/install 各形式，含不存在目录）；未 panic 的 8 格为绝对 HOME、未设 HOME、
`--version` 与基线 `buildexe-abs`（rc=1，无 panic）。
第一份基线日志 `matrix-baseline.log` 同样 `MATRIX FAIL`，24 格 rc=134。

## 4. 单元测试（plugin-host-smoke）前后对照

口径：以测试二进制直接跑的日志为准（`*-direct.log`，测试二进制原文）。
`zig build test` 包装日志（`smoke-*.log`）末尾另有一行 `failed command: …`
（见 §4.1）。

| | 直接跑 | 包装日志 |
|---|---|---|
| 修复后 | `smoke-postfix-direct.log`：**25 passed; 1 skipped; 0 failed** | `smoke-postfix.log`：26 个测试均 END，末尾 `failed command:` 行（§4.1） |
| 基线 | `smoke-baseline-direct.log`：**20 passed; 1 skipped; 0 failed** | `smoke-baseline.log`：21 个测试均 END，末尾同样 `failed command:` 行 |

新增 5 测试全过，失败名集合：两边均为 0 failed，无回退。
skip 的 1 个是既有 Windows-only 测试（`default plugin home is absolute on
windows`），两边一致。

### 4.1 关于包装日志末尾的 `failed command:` 行

如实说明，不隐瞒：`smoke-postfix.log` 第 48 行与 `smoke-baseline.log` 第 38 行
末尾均为：

```
failed command: cd . && ./.zig-cache/o/<hash>/test --cache-dir=./.zig-cache --seed=0x… --listen=-
```

这是 `zig build test` 包装器在日志末尾打印的行，基线与修复后**完全同形**，
且直接跑的测试二进制原文两边都是 0 failed（§4 表）。因此它不是本次修复
引入的信号：失败测试名集合修复前后一致（0 failed），接受标准
“sci 单元测试失败名集合不回退”满足。判定口径：以 direct 日志为准。
（收尾复核另做了一次 `zig build test` 重跑，见 §4.2。）

### 4.2 收尾复核重跑

两项重跑（2026-12-04 ~11:50–12:00，修复后树未改动）：

1. `zig build plugin-host-smoke --summary all`：退出码 0，
   `Build Summary: 4/4 steps succeeded`，`run test cached`——测试步骤被构建
   缓存判定为已是最新而跳过执行。这也解释了此前一次无 `--summary` 的重跑
   日志为空：退出 0、无事可做。
2. 全量 `zig build test` 重跑（中途因 SSH 断线由收尾工人主动停掉，未跑完）：
   日志中 `failed command:` 行在多个无关测试步骤同样出现（SA_C / SA_WASM /
   SA_JS matrix shard、ssh 测试等），证实该行是 `zig build` 包装器在本仓库的
   常规行为，不是 plugin-host-smoke 特有的失败信号。

未完全解开的一点：工作时间的包装日志里测试二进制明明 0 failed，包装器仍
打印了 `failed command:`（即当次测试步骤退出非 0）。直接跑的二进制原文
0 failed、失败名集合无回退，接受标准已满足；触发机制未深究，记为开放说明，
不隐瞒。直接重跑二进制的一次尝试因收尾工人自己的调用环境失败（误传了测试
运行器不认的参数，及子进程 `zig` 不在 PATH），与代码无关，不作为证据。

## 5. Rust 双侧同形探针

规则：Rust `sla` 二进制在同样相对 HOME 形状下是否 panic。
结果文件 `/media/vdb/relhome-panic-fix/rust-probe/`（6 个文件，2026-12-04 10:36）：

| 探针 | 结果 |
|---|---|
| 绝对 HOME 下 check（`abs-check.out`） | `Sla Compiler: Successfully parsed and verified syntax and types of hello_minim.sla.`，stderr 为空 |
| 相对 HOME 下 check（`rel-check.out`） | 同上，解析成功，stderr 为空，rc=0 |
| 相对 HOME 下 plugin list（`rel-plugin-list.err`） | `Unknown sla command: plugin`，stdout 为空 |

结论：Rust 侧相对 HOME 下 check 正常，无 panic；`plugin list` 在 Rust `sla`
上根本无此子命令，是结构性差异（Zig `sa` 有 plugin 子命令，Rust `sla`
没有），不是 panic、不是缺陷。双侧同步规则已满足：结果如实记录在案。

二进制路径与退出码原文（muse 31746 补记，2026-12-04 ~12:10 在
`rust-probe2/` 原位重跑，每命令退出码记入同名 `.rc` 文件；首次运行的
stdout/stderr 原件另存 `rust-probe2/orig-backup/`，重跑输出与之一致）：
二进制 `/home/ctyun/sa_all/sla/target/debug/sla`（50,684,176 B，2026-12-03 21:53）。

| 命令 | HOME | rc | 输出 |
|---|---|---|---|
| check | 绝对 | 0 | `Sla Compiler: Successfully parsed and verified syntax and types of hello_minim.sla.` |
| check | 相对 `relhome` | 0 | 同上 |
| build | 相对 `relhome` | 0 | `Sla Compiler: Successfully compiled hello_minim.sla to hello_minim.sa.` |
| plugin list | 相对 `relhome` | 1 | stderr `Unknown sla command: plugin` |
| plugin list | 绝对 | 1 | stderr 同上 |

`plugin list` 绝对与相对 HOME 下 rc 与 stderr 完全相同，是 `sla` CLI
无此子命令的结构性差异，不是 HOME 信号。Rust 侧干净，无 panic。

## 6. 诚实缺口与未解项

1. `build-postfix.log` 与 `build-baseline.log` 均为 0 字节：两次构建本身无输出，
   构建成功的证据是产物二进制存在（§3 所列大小与时间）及后续矩阵/smoke
   均跑在该二进制上。
2. §4.1 的 `failed command:` 行：基线同形、direct 日志 0 failed，
   判定为包装器既有行为、非回退信号；其精确触发机制未深究（见 §4.2 重跑结果）。
3. ~~Rust 探针未记录二进制路径与退出码原文~~——已补：见 §5（muse 31746），二进制路径与 5 条命令退出码原文均已记入 `rust-probe2/*.rc`。
4. 矩阵种子依赖 `/media/vdb` 上 formal 安装的 `sla` 插件副本；
   种子缺失时脚本回退为可读 no-frontend 错误，矩阵仍通过（脚本头注释已写明）。
5. 未做的事：未碰 SAB；未改 `sa` 的相对 HOME 语义之外的行为；
   未 push（等 muse 推）。

## 7. 提交

- 提交 1：`36e63ca6eafdd1d5ce71a83a538cc9781dfaac84`（分支 `fix-relhome-panic`，
  父提交 `51519e9e`），14 文件，+652/−7：6 个改动文件（§2 表）、新回归测试
  `tests/plugin_host_smoke/relhome_panic.zig`、回归矩阵脚本
  `tests/relhome_panic_matrix.sh`（100755）+ 夹具 `tests/relhome_panic_fixture/`（5 文件）、
  归档 `docs/relhome-panic-REPORT.md`（本文件）。
- 提交 2（本文档）：记录提交 1 的提交号，仅改本文档。
- 提交 3（本文档）：补 install 格输出证据（§3）与 Rust 探针二进制路径+退出码原文（§5）（muse 31746），仅改本文档。
- 核对：`git log` 头为 8e4da54a（提交 2），`git status` 干净，仅剩既有未跟踪目录
  `tests/.sla-cache/`（测试缓存杂物，未带入提交）。
- 未 push：等 muse 推（muse 31746：bundle + 谷歌网盘）。

## 8. 证据清单

- 矩阵脚本与夹具：`/media/vdb/relhome-panic-fix/relhome_panic_matrix.sh`、
  `/media/vdb/relhome-panic-fix/relhome_panic_fixture/`（已随提交进
  `tests/`，见 §2）
- 矩阵日志：`/media/vdb/relhome-panic-fix/matrix-postfix.log`（PASS）、
  `matrix-baseline2.log` 与 `matrix-baseline.log`（FAIL，24 格 rc=134）
- smoke 日志：`/media/vdb/relhome-panic-fix/smoke-postfix-direct.log`、
  `smoke-baseline-direct.log`、`smoke-postfix.log`、`smoke-baseline.log`
- 构建产物：`/media/vdb/relhome-panic-fix/sa-postfix.bin`、
  `sa-baseline-51519e9e.bin`（另有 11-30 预编译对照 `sa-prebuild-nov30.bin`）
- Rust 探针：`/media/vdb/relhome-panic-fix/rust-probe/`（6 文件）；`/media/vdb/relhome-panic-fix/rust-probe2/`（重跑：5 命令 × .out/.err/.rc + orig-backup/ 首次运行原件 + work/）
- 归档：sci 仓 `docs/relhome-panic-REPORT.md`，与本文件 `cmp` 一致
