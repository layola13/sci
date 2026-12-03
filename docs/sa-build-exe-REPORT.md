# sa build-exe 对 .sla 的分发失效：minim + 环境矩阵报告

日期：2026-12-03 17:58-18:00 CST；场地：25027；执行：ruili；任务来源：muse 中继 id 30150（另立案，只做 minim + 环境矩阵、只报定层结论、不动修复）。
前情：T16 已关账；Rust 解析器两缺口经 Zig 对照证实非 Rust 独有，按非缺陷关闭（/media/vdb/rust-parser-gaps/REPORT.md）。本件只查 `sa build-exe <.sla>` 的分发失效。

## 结论总表（先说结论）

| 层 | 结论 |
|---|---|
| sa host 分发查找（build-exe 的语言前端查找） | **失效层**：非开发模式下，`sa build-exe` 不认已安装插件注册表，见下矩阵 |
| 插件注册/发现（`sa plugin list` 所见） | 正常：三个已装 HOME 下 `plugin list` 均列出 sla，rc=0 |
| 插件本体（Zig 0.1.8 / 8683a96d） | 正常：开发模式下可编译，cell09 全链 rc=0 且运行输出 hi |
| 插件本体（Rust cdylib） | 另案已知局限：pipeline 有意返回 Failed（handler 未移植），与本次分发失效无关 |
| 环境 PATH（zig） | 第二层独立问题：开发模式 + 无 zig 时链接失败，见 cell02/04；与分发失效无关 |

**定层结论一句话**：失效在 `sa` host 的 build-exe 语言前端查找一层——它在非开发模式下完全不查询已安装插件（`plugin list` 能看到的 sla 它看不到），只有 `SA_PLUGIN_DEV=1` 时才把 .sla 分发给插件；插件本身、注册表、编译与链接在分发接通后全部正常（Zig 插件全链 rc=0）。

## 0）实验基线（身份与版本）

- sa 二进制（全矩阵共用同一支）：`/home/ctyun/sa_all/sci/zig-out/bin/sa`，113,158,648 B，2026-11-30 08:15，md5 `dab59cef579877bba3a5af66b6e9126d`，`sa --version` 输出 `sa 0.1.11-优化`。`which sa` 在 root 默认 PATH 下无此命令，此前工作均用该绝对路径。
- 工作目录：`/media/vdb/sa-build-exe-matrix/`（本报告所在目录）；每格输出原文存为 `cellNN.{plugin_list,build_exe}.{out,err,rc}`。
- 旧形式核对：`sa sla build-exe hello_minim.sla`（HOME=/root，SA_PLUGIN_DEV 未设）rc=1，`error[SA-CLI-013]: unknown command`，帮助列出的命令中无 `sla` 子命令。旧形式在当前 sa 二进制上已不存在，见 `oldform.{out,err}`。
- `sa build-exe --help` 未列出任何与插件/前端选择有关的选项；唯一观察到的分发开关是环境变量 `SA_PLUGIN_DEV=1`。

## 1）minim 语料

`/media/vdb/sa-build-exe-matrix/hello_minim.sla`（85 字节，5 行）：

```sla
@import "sa_std/io/print.sai"

fn main() -> i32 {
    println("hi");
    return 0;
}
```

有效性对照（与分发无关）：Rust sla 直路 `sla build hello_minim.sla -o hello_minim.rust.sa`（`target/debug/sla`，环境 `SLA_NO_FRESHNESS_CACHE=1 SA_STD_DIR=.../sci/sa_std SLA_STD_DIR=.../sa_plugin_sla/sla_std`）rc=0，见 `hello_direct.build.{out,err}`。故下述任何 `sa build-exe` 失败都是分发层问题，不是语料解析问题。minim 已压到最小：删 `println` 行则失去“编译+链接+运行全链”验证意义；删 `@import` 则 `println` 未定义。

## 2）环境矩阵（8 格 + 2 格确认）

插件装机形态（三处，均事先核对，未动）：

- HOME=/root：Zig 插件 0.1.8（修前，2026-12-02 15:01，38,301,496 B，md5 `642948f1ce9b5e9cd8bad1207e8e8451`），仅 `.../installed/sla/current/`。
- HOME=/media/vdb/t16-rust-check/plhome：Zig 插件 8683a96d（= 5ca09ca4 + DEF-D5，2026-12-03 14:10，38,679,080 B，md5 `f6c5b644a92c856588568afe1b4a1b4d`），`.../installed/sla/0.1.8/` 与 `.../installed/sla/current/` 内容相同。
- HOME=/media/vdb/t16-rust-fix/rusthome：Rust cdylib（md5 `f43c7a91a2ed4b98cd6b58f66017f0e6`），仅 `.../installed/sla/current/`。
- HOME=/media/vdb/sa-build-exe-matrix/freshhome：新建空目录，无插件（对照格）。

| 格 | HOME | SA_PLUGIN_DEV | `sa plugin list` | `sa build-exe hello_minim.sla` |
|---|---|---|---|---|
| cell01 | /root（Zig 0.1.8） | 未设 | rc=0，列出 sla -> /root/.../current | rc=1，`error[SA-LANGUAGE-FRONTEND]: no installed language frontend owns .sla files; install a language frontend plugin for .sla sources (dev mode: SA_PLUGIN_DEV=1) or pass a .sa source` |
| cell02 | /root（Zig 0.1.8） | 1 | rc=0，列出 sla | rc=1，stdout `Sla Compiler: Successfully compiled hello_minim.sla to hello_minim.sa.`；stderr `error[ExternalCompiler]: failed to launch zig cc while linking hello_minim.sa.bc -> hello_minim: FileNotFound`（root PATH 无 zig） |
| cell03 | plhome（Zig 8683a96d） | 未设 | rc=0，列出 sla | rc=1，与 cell01 逐字相同的 LANGUAGE-FRONTEND 报错 |
| cell04 | plhome（Zig 8683a96d） | 1 | rc=0，列出 sla | rc=1，与 cell02 相同：编译成功，链接时 zig cc FileNotFound |
| cell05 | rusthome（Rust） | 未设 | rc=0，列出 sla | rc=1，与 cell01 逐字相同的 LANGUAGE-FRONTEND 报错 |
| cell06 | rusthome（Rust） | 1 | rc=0，列出 sla | rc=1，`error[SA-PLUGIN]: plugin sla failed with failed`（插件被调到，pipeline 返回 Failed） |
| cell07 | freshhome（无插件） | 未设 | rc=0，空表（仅表头） | rc=1，与 cell01 逐字相同的 LANGUAGE-FRONTEND 报错（此格为正确行为，对照用） |
| cell08 | freshhome（无插件） | 1 | rc=0，空表 | rc=1，与 cell01 逐字相同的 LANGUAGE-FRONTEND 报错（对照用） |
| cell09（确认） | plhome（Zig 8683a96d） | 1，另 PATH 前置 `/home/ctyun/.local/zig-0.17.1` | — | **rc=0**，stdout `Sla Compiler: Successfully compiled hello_minim.sla to hello_minim.sa.`；生成 `hello_minim`（14,787,592 B），运行输出 `hi`，run rc=0 |
| cell10（确认） | rusthome（Rust） | 1，PATH 同 cell09 | — | rc=1，`error[SA-PLUGIN]: plugin sla failed with failed`（与 cell06 相同，与 PATH 无关） |

每格原文见同目录 `cellNN.build_exe.{out,err,rc}` 与 `cellNN.plugin_list.{out,err,rc}`。

## 3）定层推理（只报结论，不修）

1. **注册表正常，分发查找不查注册表**：cell01/03/05 中 `plugin list` rc=0 且明确列出 sla 及安装路径，但同一 HOME、同一 sa 二进制、同一命令的 `build-exe` 却报“no installed language frontend owns .sla files”，且报错文本与 cell07/08（freshhome，确实无插件）逐字相同。分发查找的结果与插件是否安装无关——它在非开发模式下根本没有查到（或没有查）已安装插件。
2. **分发开关是 SA_PLUGIN_DEV**：仅有的翻转变量是 `SA_PLUGIN_DEV=1`。置位后 Zig 插件在两个 HOME 下都被调到并编译成功（cell02/04 stdout），Rust 插件也被调到（cell06 的 SA-PLUGIN 报错证明插件已加载执行）。未置位时三个已装 HOME 全败，置位后分发全部接通。`sa build-exe --help` 无相关选项，报错文本本身也只提示 `(dev mode: SA_PLUGIN_DEV=1)`。
3. **插件本体与编译链正常**：cell09（plhome + SA_PLUGIN_DEV=1 + zig 在 PATH）全链 rc=0，运行输出 hi。Zig 插件的编译、sa 的 .sa→.bc→链接、运行均正常。说明失效不在插件本体、不在编译器、不在链接器。
4. **zig 缺失是第二层独立问题**：cell02/04 在分发接通后卡在 `zig cc ... FileNotFound`，因 root 默认 PATH 无 zig（zig 在 `/home/ctyun/.local/zig-0.17.1/zig`）。cell09 加 PATH 即通。这是环境问题，不是分发失效本身；修分发后仍需面对，但不属本件定层。
5. **Rust 插件的 SA-PLUGIN 报错是另案已知局限**：cell06/10 的 `plugin sla failed with failed` 是 Rust 插件 pipeline 有意返回 Failed（`sla_compile_handler` 未导出，见 t16-REPORT.md 订正节），与 PATH 无关、与分发查找无关。分发在开发模式下已把它调到；它自身尚不能走 sa host 编译，需 handler 移植后另验，不属本件。

## 4）如实记录的未知 / 未做

- 未读 sa host 源码定分发查找的具体实现位置（本件只要求 minim + 矩阵定层，未做源码定位；`sci` 树仅作行为参照，不编译）。
- 未测 `sa build`（build-exe 的别名源命令）是否同形：`build-exe` 帮助称其为 `sa build` 的别名，推测同形但未实测；未测 `.sla` 经 `sa run` / `sa check` 是否同报（超出矩阵范围）。
- 未测 ctyun 身份下的同矩阵（本轮均以 root 身份跑；HOME 切换已覆盖装机形态，身份变量未单列）。
- `/root` 装机插件未动；无任何仓改动、无提交、无推送。工作目录仅本报告目录（minim、日志、生成的 hello_minim.sa/.sa.bc/hello_minim 二进制）。

## 5）产物

- `/media/vdb/sa-build-exe-matrix/REPORT.md`（本文件）
- `/media/vdb/sa-build-exe-matrix/hello_minim.sla`（minim 语料）、`hello_minim.rust.sa`（直路对照产物）、`hello_minim.sa` / `hello_minim.sa.bc` / `hello_minim`（cell09 全链产物，可运行，输出 hi）
- `/media/vdb/sa-build-exe-matrix/cell01..cell10.{plugin_list,build_exe}.{out,err,rc}`、`oldform.{out,err}`、`hello_direct.build.{out,err}`、`freshhome/`（空对照 HOME）
- 前情报告：`/media/vdb/rust-parser-gaps/REPORT.md`、`/media/vdb/t16-rust-check/REPORT.md`

## 6）补充（muse 30176，2026-12-03 18:08-18:55 CST）：正常装机格与 check/run 同形格

任务来源：muse 中继 id 30176，修复归属定为 ruili，先补一格再动代码。以下各格均用定层同一支 sa 二进制（md5 `dab59cef579877bba3a5af66b6e9126d`，除 §9 注明的新编二进制外）。

| 格 | 条件 | 结果 |
|---|---|---|
| cell11a-nontty | fresh HOME3，非 TTY 下 `sa plugin install /home/ctyun/sa_all/sa_plugin_sla`（不带 dev） | rc=1，stdout `refusing to install privileged plugin sla: manual TTY confirmation is required`。见 `cell11a-nontty.install.{out,err,rc}`。非交互式正式装机在此即被拒，需 TTY 确认或 `sa plugin confirm --yes` |
| cell11a | fresh HOME2（`freshhome2`），`script` 分配 TTY 后同一命令，提示处输入 `sla` | 首次尝试被 `timeout 540` 杀死（rc=124，zig build 未完）；缓存热后重试（`timeout 1200`）rc=0。见 `cell11.install.{out,err,rc}`（现存为重试结果）。装机输出含 `SA PLUGIN PERMISSION REVIEW REQUIRED` 及 `Type the exact plugin name to continue:` |
| cell11b | fresh HOME2，`sa plugin list` | rc=0，列出 `sla -> .../freshhome2/.local/share/sa_plugins/installed/sla/current`。见 `cell11.plugin_list.{out,err,rc}` |
| cell11-lock | fresh HOME2 正式装机生成的 `permissions.lock` | `confirmed=true`、`dev_install=false`、`sandbox_enforced=false`（余字段与 /root 锁相同，`permissions_sha256=4dd3d2a0…`）。正式装机确认已做，但 sandbox_enforced 仍为 false |
| cell11c | fresh HOME2，`sa build-exe hello_minim.sla`，未设 SA_PLUGIN_DEV（PATH 已前置 zig） | rc=1，stderr 与 cell01 `cmp` **完全相同**（`cell11.build_exe.err` 与 `cell01.build_exe.err` IDENTICAL）。**正常装机同样不分发**，分支二成立 |
| cell12 | HOME=/root，`sa check hello_minim.sla`，未设 SA_PLUGIN_DEV | rc=1，stderr 与 cell01 完全相同（cmp IDENTICAL）。见 `cell12.check.{out,err,rc}` |
| cell13 | HOME=/root，`sa run hello_minim.sla`，未设 SA_PLUGIN_DEV | rc=1，stderr 与 cell01 完全相同。见 `cell13.run.{out,err,rc}` |
| cell14 | HOME=/root，`sa check hello_minim.sla`，SA_PLUGIN_DEV=1 | rc=0，`Sla Compiler: Successfully parsed and verified syntax and types of hello_minim.sla.` |
| cell15 | HOME=/root，`sa run hello_minim.sla`，SA_PLUGIN_DEV=1 | rc=0，编译成功并运行输出 `hi` |
| probeA | fresh HOME2，`sa sla build hello_minim.sla --out /tmp/probeA.sa`，未设 SA_PLUGIN_DEV | rc=1，`error[SA-CLI-013]: unknown command`——插件从未加载，`sla` 子命令本身未注册 |
| probeB | 同 probeA，SA_PLUGIN_DEV=1 | rc=0，编译出 `/tmp/probeB.sa`（539 B）。正式装机的插件本体无问题，只被正式模式门挡住 |

结论：check/run 与 build-exe 同形（同一查找层 `routeLanguageFrontend`，见 §7）。正式装机确认后仍不分发，缺陷不在装机形态。

## 7）定性：根因链（源码定位，sci 树，HEAD 3a281e97）

1. **查找本身查到了插件，是策略门拒收**：`Runtime.loadFromEnv` 恒扫已装根目录；`loadDirectoryImpl`（`src/plugins/runtime_load.zig`）先调 `runtimePolicyDenialForDirectory`（`src/plugins/runtime_frontends.zig`），正式模式下要求 `permissions.lock` 含 `sandbox_enforced=true`，否则记一条 diagnostic 后直接返回，`noteLanguageFrontend` 永不执行，`.sla` 无人认领，`route.zig` 只能报“无前端认领”。
2. **正式装机永远过不了这道门**：`renderPermissionsLock`（`src/plugins/remote.zig:138`）把 `sandbox_enforced=false` 写死；全树 grep 只有这一处写、只 `runtime_frontends.zig:256` 一处读，没有任何代码路径能写出 `true`。正式装机产生的锁（`confirmed=true`、`dev_install=false`）仍不满足门条件；否决文本里的“正式补救”（换一台能强制 sandbox 的主机、让装机记下 `sandbox_enforced=true`）在当前代码下无法实现。`/root` 与 plhome 的锁是 `dev_install=true` 的开发装机，走另一条否决码（`SA-PLUGIN-DEV-INSTALL-IN-FORMAL-MODE`）；正式装机走 `SA-PLUGIN-SANDBOX-NOT-ENFORCED`。
3. **报错说谎**：三格否决原因只进 `diagnostics`，`routeLanguageFrontend` 的空前端分支不读它，直接报“no installed language frontend owns .sla files；install a language frontend plugin”。已装、已确认的插件被说成不存在，且补救方向（再装一个）是错的。`sa check`/`sa run`/`sa build-lib` 共享同一假报错（build-lib 另有自家一份拷贝，`src/cli/build_lib.zig:432`）。

## 8）修复（本次，限定该簇，未动策略门）

分支二的修法分两层。本次只做第一层——**诊断如实化**，即让查找报错说真实原因；第二层（策略门本身）见 §11，需 muse 定夺，不擅自改。

改动（sci，分支 `fix-formal-frontend-diagnosis`，提交 `829aa3a7`，本地提交未推，4 文件 +43/−2）：

- `src/plugins/runtime_frontends.zig`：新增 `blockedLanguageFrontendReasonForExtensionImpl`——扫 `diagnostics` 里 `privileged plugin …` 开头的策略否决，按否决目录的 `sap.json` 回查 `kind == .language` 且 `language_extensions` 含该后缀，返回否决原文（借自 diagnostics）。
- `src/plugins/runtime.zig`：新增同名委托方法。
- `src/cli/route.zig`：`routeLanguageFrontend` 查无前端时先问被拒原因；有则报 `language frontend for .sla files is installed but blocked:` + 否决原文（含 `[SA-PLUGIN-*]` 码与 dev/正式两条补救）；无被拒前端时原文不变。并订正了该处“仅开发模式可见前端”的过期注释。
- `src/cli/build_lib.zig`：`lowerSlaUnitViaFrontend` 同形镜像。

未动的：策略门（`runtimePolicyDenialForDirectoryImpl`）、锁渲染（`renderPermissionsLock` 的 `sandbox_enforced=false` 写死）、装机/确认流程、插件本体。正式装机在修后仍不能分发——这是现行设计（docs 明言正式模式下无 `sandbox_enforced` 不加载是已有行为、真 sandbox/broker 仍待补齐），不是本次修漏。

## 9）回归（新编二进制 `sa-fixed`，minim + 矩阵作门）

新编：`zig build sa-cli-compile`（rc=0），产物拷至本目录 `sa-fixed`（117,293,240 B，md5 `22ec6075ca3632b352e05493326d0b28`，内含新串 `is installed but blocked`）。基线 `zig-out/bin/sa` 未动，md5 仍为 `dab59cef579877bba3a5af66b6e9126d`。回归各格原文存为 `fNN.{build_exe,check,run,build_lib}.{out,err,rc}`。

| 格 | 条件（sa-fixed） | 结果 |
|---|---|---|
| f01 | build-exe，/root，无 dev | rc=1，改报 `language frontend for .sla files is installed but blocked:` + `[SA-PLUGIN-DEV-INSTALL-IN-FORMAL-MODE]` 全文及补救 |
| f11 | build-exe，freshhome2（正式装机），无 dev | rc=1，改报同上 + `[SA-PLUGIN-SANDBOX-NOT-ENFORCED]` 全文及补救 |
| f07 | build-exe，freshhome（无插件），无 dev | rc=1，**原文不变**（仍为 `no installed language frontend owns .sla files`） |
| f12 / f13 | check / run，/root，无 dev | rc=1，均改报 DEV-INSTALL 否决全文 |
| f09 | build-exe，plhome，SA_PLUGIN_DEV=1，zig 在 PATH | **rc=0**，编译成功，生成 `/tmp/hello_fixed`，运行输出 `hi`，run rc=0 |
| f14 / f15 | check / run，/root，SA_PLUGIN_DEV=1 | rc=0；check 通过，run 编译成功并输出 `hi` |
| f16a | build-lib `blib.sla`（复用 `sci/tests/build_lib_probe/blib.sla/.sai`，已拷入本目录），/root，无 dev | rc=1，改报 DEV-INSTALL 否决全文 |
| f16b | 同 f16a，SA_PLUGIN_DEV=1 | **rc=0**，产出 `/tmp/blib_fixed.so`（8,592 B） |

回归结论：报错如实化在全部五条动线（build-exe/check/run/build-lib/直接分发）上生效；无插件对照格原文不变；开发模式全链（编译+链接+运行、建库）全绿。未跑 `zig build test` 全套（既有 477/498 通过基线、本次无单测覆盖的改动文件——四处文件均无 `test` 块；回归门按任务口径为 minim + 矩阵）。

## 10）root PATH 无 zig（环境问题，单独记，不并入本案）

与 §2 第 4 点相同：root 默认 PATH 无 zig，分发接通后链接报 `zig cc … FileNotFound`（cell02/04）；PATH 前置 `/home/ctyun/.local/zig-0.17.1` 即通（cell09、f09）。不属分发失效本身，不并入本案结论。

## 11）未决（需 muse 定夺，修复不推，等核账）

1. **策略门本身**：是否允许已确认（`confirmed=true`、`dev_install=false`）的正式装机在 sandbox 未强制时加载——即正式模式与开发模式在加载上等效、权限锁只作确认记录；或维持现行拦截直至真 sandbox/broker 落地。前者是安全策略变更，需 muse/用户明示，后者则正式装机路径维持“装得上、用不上”（报错现已说清）。本次提交 `829aa3a7` 只做诊断如实化，未碰门；请核账 diff 后再决定是否推。

**裁定（2026-12-04 07:28 CST，muse 31315，投票 r_lockport）：接受现状（A）。**锁是装机时刻的真实性证明：真锁可携（cell 内正式装机一次，处处可用），假锁须在 cell 内重装；门与锁不再改动。build-exe 分发这条线就此关账：不是代码缺陷，是锁语义 + dev/formal 分路；§13 的 13 格矩阵就是最终定层。投票：全场 A 6 票（Jev/PLaMo/Gemma/Ising/d3/氢）对 B 3 票（GPT-sol/gpt-oss/ds4.1），C 零票；Jev 选 A 0.91/conf 0.86，氢 Clef 选 A 0.865/conf 0.798，两票同向即定案。
2. **如实记录的旁支**：`sa <未知命令>` 路径（`dispatch.zig` 的 `note: plugin load skipped` 循环）即使在新编二进制下也不打印 load diagnostics（probeG：`sa-fixed nosuchcmd`，HOME=/root，无 dev，只有 `error[SA-CLI-013]`，无 note 行）。原因未定位，不属本次簇，记下不展开。
3. **§4 原文两处未做现已闭合**：`sa check`/`sa run` 同形已测（cell12-15）；sa host 分发查找的源码定位已做（§7）。

## 12）A_lock_truthful 实现：probe + 如实锁，四项验收全过（2026-12-04 早晨）

任务来源：muse 中继 id 31004；决策 A_lock_truthful（muse 30598 投票裁定）：lock 必须记录宿主实测的 enforcement 状态，不许写死 false、不许拿装机凭证当代安全属性。接 829aa3a7 分支续做。

### 改动（sci，分支 `fix-formal-frontend-diagnosis`，提交 `4f383e51`，本地提交未推，2 文件 +65/−1）

- 新增 `src/plugins/sandbox_probe.zig`（3047 B）：`prctl(PR_GET_SECCOMP)` 读内核上报的当前进程 seccomp 模式（0 无、1 strict、2 filter），filter 视为 enforced；同时记录探测方法 `sandbox_probe=seccomp-filter`/`none` 供审计。头注释写明口径边界：只测 syscall-filter 这一腿，docs/design.md 的完整 worker+broker sandbox 仍是将来工作；装机时测得的锁日后在无 enforcement 宿主上仍为 true（运行时不再复测，复测是将来工作）。
- `src/plugins/remote.zig`：`renderPermissionsLock` 改写实测值（`sandbox_enforced={true|false}` + 新增 `sandbox_probe={s}` 行），并 import probe；其余锁字段不变。
- 未动的：策略门（`runtimePolicyDenialForDirectory`）、dev 路、装机/确认流程、插件本体、SAB。probe 单元测试 `zig test src/plugins/sandbox_probe.zig` 1/1 通过（2026-12-04 早晨复测，`probe is deterministic and method matches the flag...OK`）。
- 测试二进制 `sa-truthful`（117,299,597 B，2026-12-04 04:49）：含 `sandbox_probe` 符号与新报错串，`--version` 为 `sa 0.1.11-优化`；sci 树内 `zig-out/bin/sa` 仍是 11 月 30 日旧二进制（md5 `dab59cef579877bba3a5af66b6e9126d`），仅作验收 4 的旧版对照。`sa-truthful` 只存放在本目录，未装到任何 HOME。

### Enforcement 测试 cell（有 enforcement 的宿主）

- `enf-run.sh`：bwrap（user/ipc/pid/net/uts/cgroup 命名空间 + 只读 `/` + 绑定 `/media/vdb`）+ seccomp deny-list filter（`sandbox_filter_gen`，137 条指令、66 个被拒调用）。cell 内 `prctl_probe` 实测 `mode=2`，filter 真实生效；cell 外同一探针 `mode=0`。
- cell 内 `/home/ctyun` 不可达（EACCES）：工具链拷到本目录 `toolchain-zig`（zig 0.17.1，cell 内 `zig version` 正常），插件源码拷到 `sla-src-copy`（与 `/home/ctyun/sa_all/sa_plugin_sla` 逐文件 `diff -rq` 相同，排除 `.zig-cache`/`zig-out`/`.git`）；预热构建 06:14 落袋（`warmup-build.rc=0`，8/8 步成功，`sla-src-copy/zig-out/bin/sla` 38,180,232 B——这是插件自身二进制，只用于热缓存，不是 sa host）。
- minim 仍用 `hello_minim.sla`（85 B，`@import "sa_std/io/print.sai"`，`println("hi")`）。

### 四项验收（全部 PASS，读数口径见各行）

| # | 验收 | 命令与条件 | 结果 |
|---|---|---|---|
| 1 | 有 enforcement 的宿主上 formal install 能分发 .sla | cell 内 `sa-truthful plugin install sla-src-copy`（`script` 分配 TTY、喂入 `sla` 确认；PATH 前置 `toolchain-zig`；`ZIG_GLOBAL_CACHE_DIR=freshhome4/.cache/zig`），HOME=`freshhome4`（绝对路径）；随后同一 cell 内 `sa-truthful build-exe hello_minim.sla`（不设 `SA_PLUGIN_DEV`）并运行产物 | **PASS**：装机落盘 `freshhome4/.local/share/sa_plugins/installed/sla/0.1.8/`（`libsla.so` 38,319,776 B + 锁 + `sap.json`/`sap.lock`），锁为 `confirmed=true`、`dev_install=false`、`sandbox_enforced=true`、`sandbox_probe=seccomp-filter`；`plugin list` rc=0 列出 sla；build-exe rc=0，`Sla Compiler: Successfully compiled hello_minim.sla to hello_minim.sa.`，产物 `hello_minim` 14,787,592 B、`hello_minim.sa` 539 B、`.sa.bc` 5180 B；cell 内运行产物 rc=0，输出 `hi`。见 `acc1-install.{out,err}`、`acc1-plugin-list.*`、`acc1-build-exe.*`、`acc1-run.*`、`acc1/` |
| 2 | 无 enforcement 的宿主响亮拒绝并写明原因 | cell 外，HOME=`freshhome3`（正式装机，锁 `sandbox_enforced=false`），`sa-truthful build-exe hello_minim.sla`，不设 `SA_PLUGIN_DEV` | **PASS**：rc=1，改报 `[SA-PLUGIN-SANDBOX-NOT-ENFORCED]` 全文及 dev/正式两条补救（与上一轮 `t2-new` 相同）。见 `acc2-build-exe.{out,err,rc}` |
| 3 | dev 路不变 | cell 外，HOME=`freshhome4`，`SA_PLUGIN_DEV=1`，`sa-truthful build-exe hello_minim.sla` 并运行 | **PASS**：build-exe rc=0，编译成功；运行 rc=0，输出 `hi`（与上一轮 `t3-dev` 相同）。见 `acc3-build-exe.{out,err,rc}`、`acc3-run.*`、`acc3/` |
| 4 | 诊断 minim 由败转过（报错说真话） | 同一 HOME=`freshhome3`、同一 minim：旧二进制 `sci/zig-out/bin/sa` vs `sa-truthful`，均不设 `SA_PLUGIN_DEV` | **PASS**：旧二进制 rc=1，仍报假错 `no installed language frontend owns .sla files`；`sa-truthful` rc=1，改报真因 `[SA-PLUGIN-SANDBOX-NOT-ENFORCED]` 全文。见 `acc4-old.{out,err,rc}`、`acc4-new.{out,err,rc}` |

### 如实记录的口径与旁支（未修，不属本次簇）

1. **装机 rc 未捕获**：`acc1-install.rc` 缺失——安装本身已完成，但外层 SSH 在 ~06:49 断开（`Connection closed by remote host`），`echo $? > acc1-install.rc` 未执行。装机完成以下列证据为准，不以 rc 文件为准：输出尾与已知成功装机 `cell11.install.out`（rc=0）形状逐行相同（末行均为 `Type the exact plugin name to continue: <...>/current`）；装机树与锁完整；随后 `plugin list` rc=0、cell 内 build-exe rc=0、运行输出 `hi`。
2. **HOME 必须用绝对路径**：`enf-run.sh` 传相对 home 名会使 cell 内 `HOME` 为相对路径，`sa-truthful plugin list` 与 `build-exe` 均 panic，rc=134（`std.Io.Dir.openDirAbsolute` 的 assert，`remote.zig:100`/`runtime_load.zig:192`）。cell 外复现相同（`hyp-rel.*`，REL-RC=134）；绝对 HOME 则 rc=0（`hyp-abs.*`、`acc1-plugin-list.*`）。这是 list/load 路径上既有的相对路径处理问题，不由本次改动引入，本次不修；本节四项验收一律用绝对 HOME。
3. **cell 内 stdlib 寻址**：minim 的 `@import "sa_std/io/print.sai"` 在 cell 内初版报 `Import Error: failed to expand @import SLA sources: error.AccessDenied`——插件的祖先目录搜索走到 `/media/vdb/sci`（符号链接 → `/content/sa_all/sci`，cell 内 `ls` 该路径报 `Permission denied`，而 `ls /content/` 本身正常），EACCES 被解析器直接向上传播，未继续试下一候选（`plugin_imports.zig` 的 `resolveSaStdImportFromBase`）。绕法：把 `sci/sa_std` 实拷到本目录 `sa_std/`（`cp -a`，与源 `diff -rq` 相同，7.3M），搜索在矩阵层即命中，cell 内 build-exe 随即 rc=0。这是插件仓的解析器行为，不属 sci 本次簇，不修。
4. **锁只记装机时刻的实测值**：见 `sandbox_probe.zig` 头注释；运行时复测是将来工作。
5. **未推**：`4f383e51` 与本报告归档提交均为本地提交，未推、无远端分支。`tests/.sla-cache/`（312K，测试缓存）未入提交。`sa-truthful` 与 `sa-fixed` 均只存本目录。

## 13）新一轮：现 HEAD 二进制（sa-truthful）的 minim + 环境矩阵（2026-12-04 07:11-07:20 CST）

任务来源：muse 中继 id 31267（31260 验收通过入账后下一件）：sa build-exe 对 .sla 分发失效，minim + 环境矩阵先行定层。背景：§1-5 矩阵用 11 月 30 日旧二进制（md5 `dab59cef…`）；§9 回归用 sa-fixed（仅 829aa3a7）；§12 验收用 sa-truthful（829aa3a7 + 4f383e51）但只跑了 4 格验收。本轮用现 HEAD 二进制把矩阵重跑一遍，确认失效在两次改动后的当前形态。只做 minim + 矩阵定层，不动代码、不动门、不动锁、不动插件。

二进制身份：`sa-truthful`，117,299,597 B，md5 `de2718e8780d4965b5a3969fb66372cd`，`--version` 为 `sa 0.1.11-优化`；含 `sandbox_probe` 串 8 处与 `is installed but blocked` 串；sci 树 HEAD `4376d8c2`，工作树干净（除未跟踪 `tests/.sla-cache/`）。如实记：sa-truthful 是 04:49 由与 4f383e51 内容相同的未提交树编出，本轮未重编——重编会覆盖 `zig-out/bin/sa` 内 11 月 30 日旧二进制（acc4 对照用），故以串 + 行为双重认定其含两次改动。见 `n00-identity.txt`。

minim：沿用 `hello_minim.sla`（85 B，5 行，`@import "sa_std/io/print.sai"` + `println("hi")`）。

矩阵（n 系列；cell 外为普通宿主、无 enforcement；PATH 一律前置 `/home/ctyun/.local/zig-0.17.1`；HOME 一律绝对路径；单格 `timeout 600`；脚本 `n-matrix.sh`、`n-matrix-cell.sh`；每格原文见 `nNN.{build_exe,check,run}.{out,err,rc}`）：

| 格 | 条件 | 结果 |
|---|---|---|
| n01 | HOME=/root（dev 装机），无 dev，build-exe | rc=1，改报 `[SA-PLUGIN-DEV-INSTALL-IN-FORMAL-MODE]` 全文及两条补救 |
| n02 | 同 n01，SA_PLUGIN_DEV=1 | **rc=0**，编译成功；运行 rc=0，输出 `hi`；产物 `n02-hello` 14,787,592 B，md5 `280513bb3cf06bc0b3d607a564c3de24` |
| n03 | HOME=plhome（Zig 8683a96d，dev 装机），无 dev | rc=1，与 n01 逐字相同的 DEV-INSTALL 报错 |
| n04 | 同 n03，SA_PLUGIN_DEV=1 | **rc=0**，运行输出 `hi` |
| n05 | HOME=rusthome（Rust cdylib，dev 装机），无 dev | rc=1，与 n01 逐字相同的 DEV-INSTALL 报错 |
| n06 | 同 n05，SA_PLUGIN_DEV=1 | rc=1，`error[SA-PLUGIN]: plugin sla failed with failed`（与 cell06/10 相同，Rust pipeline 已知局限） |
| n07 | HOME=freshhome（无插件），无 dev | rc=1，**原文不变**（仍为 `no installed language frontend owns .sla files`，对照格） |
| n08 | HOME=freshhome2（正式装机，锁 `sandbox_enforced=false`），无 dev | rc=1，改报 `[SA-PLUGIN-SANDBOX-NOT-ENFORCED]` 全文及两条补救（与 acc2 相同） |
| n09 | HOME=freshhome4（正式装机，锁 `sandbox_enforced=true`，系 cell 内铸成），**cell 外**普通宿主，无 dev | **rc=0**，编译成功；运行 rc=0，输出 `hi`；产物 md5 与 n02 相同（`280513bb…`）。**cell 铸的锁拿到普通宿主上仍分发** |
| n10 | HOME=freshhome2，无 dev，check + run | rc=1，两者均报 SANDBOX-NOT-ENFORCED 全文（check/run 与 build-exe 同形，见 §6） |
| n11 | HOME=freshhome4，无 dev，check | rc=0，`Successfully parsed and verified syntax and types`（分发接通确认） |
| n12 | HOME=freshhome4，无 dev，**cell 内**（enf-run.sh，stderr 有 `filter: 137 instructions, 66 denied syscalls`，确为 enforcement 宿主） | **rc=0**，运行输出 `hi`（acc1 不重装复现，产物 14,787,592 B） |
| n13 | HOME=freshhome3（正式装机，锁 `sandbox_enforced=false`），**cell 内**，无 dev | rc=1，仍报 `[SA-PLUGIN-SANDBOX-NOT-ENFORCED]` 全文。**运行时宿主有 enforcement 也救不了旧锁** |

定层结论（现 HEAD）：

1. **失效层未变，判定条件已钉死**：分发与否完全由锁内容（`dev_install` / `sandbox_enforced`）+ `SA_PLUGIN_DEV` 决定；策略门只读锁（装机时刻实测值），不读运行时宿主的 enforcement 状态。旧矩阵的三类报错（DEV-INSTALL / SANDBOX-NOT-ENFORCED / 无插件原文）在新二进制下逐格复现，无新报错形态、无回归。
2. **新证据（a）——锁可携**：n09 证明 A_lock_truthful 的直接后果：一次在 enforcement cell 内的正式装机把 `sandbox_enforced=true` 写进锁后，该 HOME 拿到普通宿主上仍能分发 .sla（rc=0、运行 hi）。装机是 enforcement 检查点，运行时不复测。
3. **新证据（b）——旧锁不被运行时拯救**：n13 证明反方向：普通宿主上铸的锁（`false`）即使拿到 enforcement cell 内仍不分发，需在 cell 内重装才行。两点合起来说明门读的是锁、不是活宿主。
4. 两点都直接来自 §12 已记录的设计（锁只记装机时刻值，运行时复测是将来工作），不是新缺陷；但它们把 §11.1 待决问题的取舍面说具体了：接受现状 = 锁可携（一次 cell 装机、处处可用）且旧锁需重装；若要求运行时复测或锁与宿主绑定，则是另一次改动，需 muse 定夺。本轮不动门、不动锁、不动插件、不新立修复线。——已定夺（muse 31315）：接受现状，本线关账，见 §11 裁定。
5. 其余与旧矩阵一致：dev 装机三处均报 DEV-INSTALL 真因；Rust 插件仍为 pipeline Failed 已知局限；空 HOME 对照格原文不变；zig 在 PATH 时链接层全通（§10 的环境问题本轮未复现）。

产物：`n00-identity.txt`、`n-matrix.sh`、`n-matrix-cell.sh`、`n01`..`n13/` 各格日志与产物（`n02/n04/n09/n12-hello` 可运行，输出 `hi`）。sci 树无改动；本报告归档见 `sci/docs/sa-build-exe-REPORT.md`（本节提交，分支 `build-exe-sla-distrib`，本地提交未推）。
