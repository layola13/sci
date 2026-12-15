# RESULT-55177 ruili 实现段（2026-12-15，muse relay 55177 派单）

派单原文：「ruili 55142 验收：Windows process 门入账，整链待代推。下一段：路径归一化，基线 d38195f8。普查 fsListAllows 与 Windows/POSIX 路径形态，反斜杠、盘符、UNC、大小写、点段与尾斜杠先写 fail-before 探针；最小归一化不得放宽 allow-list，不得让点点段或符号链接绕过，denial 保持10。Windows 交叉编译、Linux 定向失败名集不新增，RESULT+bundle、提交回读。」

## 基线现核
- 25027 hostname 0bjhddea-RWzdJRUy7S 相符（VPS1 31.58.87.230 入口）。开工 /media/vdb 可用 58G（>40G 红线，未清理），段末同为 58G。
- 段树 /media/vdb/ruili/55177/sci 自 55142 树复制（排除 .zig-cache/zig-out/target/.sa_cache），新分支 policy-path-normalize-55177 叠 d38195f8ee7eaa342ff815f6eb0bf39470aa947d，链 53197 edf1de5a → 54911 fa806ba7 → 55051 5f372c7f → 55142 d38195f8。55142 原树未动。

## 普查结论（改前）
- 唯一 fs 路径匹配点：src/runtime/sa_policy.zig fsListAllows（decide 的 allow_list fs 分支调用），JS 镜像 src/emit_js/runtime_policy.zig fsListAllows。改前算法：entry 去尾 '/' 后与 path 做字节前缀比较（相等或 prefix+'/'）。fsEntriesSubset（context 派生收窄）同形字节前缀。run 类别是 stringListHas 精确匹配，无前缀面。policyAllows/fs 门调用方原样传路径字符串，POSIX/Windows 两侧均无预归一化。
- 各形态改前行为（探针实测，见下）：

| 形态 | 改前 | 性质 |
|---|---|---|
| `..` 点点段 | `/srv/data/../secret` 匹配 grant `/srv/data`；相对 `data/../secret` 同；`C:/data/../secret` 同 | **绕过** |
| 空 entry | 空前缀匹配一切绝对路径 | **绕过** |
| 派生 subset | 子 entry `/srv/data/../secret` 被判为 `/srv/data` 的子集 | **派生放宽** |
| `.` 段 / 双斜杠 | `/srv/./data/file`、`//` 形态不匹配 | 误拒 |
| 尾斜杠 | entry 尾 '/' 已处理；path 尾 '/' 靠 prefix+'/' 命中 | 基本可用 |
| 反斜杠（Windows） | `C:\data\file` 连同形 entry `C:\data` 都不匹配（分隔符只认 '/'） | 误拒（Windows allow-list 子路径基本失效） |
| 盘符 | `c:/` vs `C:\`、盘符根 `C:\` 不匹配 | 误拒 |
| UNC | `\\server\share\data\file` 不匹配同形 entry | 误拒 |
| 大小写 | 两侧均大小写敏感；Windows 文件系统不敏感 | Windows 误拒；POSIX 敏感是正确语义 |
| 符号链接 | 纯词法前缀，链内路径放行、OS 跟随到 grant 外 | **绕过（词法层不可解，见残差）**；Linux bound-object 层（fs_read_scope openat2 beneath+no_symlinks）仅覆盖 metadata/read-bound/unlink，Windows 无等价物（55051 已登记） |

## 改动（2 文件代码 + 探针/RESULT，denial 不变）
| 文件 | 改动 |
|---|---|
| src/runtime/sa_policy.zig | +243/-14（含既有 derivation 测试内扩 11 条断言，总数仍 364）。新增词法归一化 normalizeFsPath + normalizedFsAllows，fsListAllows/fsEntriesSubset 改走归一化比较；显式语义变体 fsListAllowsFor/fsEntriesSubsetFor(list, path, windows)，原生包装按 builtin.os.tag 传 windows。 |
| src/emit_js/runtime_policy.zig | +86/-9。JS 镜像同一算法，windows = process.platform==='win32'（JS 无派生/subset 面，普查确认 0 命中）。 |

归一化口径（只归一化比较形态，不放宽 grant）：
- `.`/空组件丢弃，`..` 弹上一组件后比较——选「解析后比较」而非「见 .. 直接拒绝」：`sub/../file` 等合法形态不误拒，逃逸形态解析后落在 grant 外自然拒绝。POSIX/盘符/根相对锚点处 `..` 按 OS 语义钳制在根；相对路径前导 `..` 保留且须与 entry 前导 `..` 深度精确相等（entry `..` 不得放行 `../..`）。
- Windows 语义仅在 Windows 构建/win32 JS 生效：反斜杠为分隔符、ASCII 大小写折叠（含盘符）、盘符绝对/盘符相对/根相对/UNC 锚点互不混同、`\\?\C:\` 与 `\\?\UNC\` verbatim 映射到普通锚点、`\\.\` 设备命名空间不匹配任何 grant、UNC 处 `..` 弹 share 判无效 fail-closed。POSIX 语义下反斜杠是文件名字符、大小写敏感，均不折叠——折叠只在文件系统本身不敏感的平台做，不构成放宽。
- 空 entry/空 path/含 NUL 不匹配任何东西（空 entry 改前放行一切绝对路径，本段按绕过修复，fail-closed 行为变化明说）。entry `.`（相对 cwd）只放行不逃逸的相对路径。
- 归一化为纯词法、无 I/O（sa_policy 设计约束不变）；scratch 分配走 8KiB 栈缓冲、堆兜底，分配失败拒绝不放行。allow 模式（allow-all）与 legacy 无 policy 环境不经匹配器，行为不变；denial 仍由调用方映射 PERMISSION_DENIED=10，本段未动任何 denial 映射。

## 验证
- fail-before（probe_55177.zig，46 例同表，probe-55177-before.log）：rc=1，fails=23。绕过类：POSIX `..` 逃逸 ×3、空 entry 放行 `/etc/passwd`、subset 派生放宽、Windows 斜杠形态 `..` 逃逸；其余为 Windows 反斜杠/盘符/UNC/大小写与 POSIX `.`/双斜杠误拒。探针在改前树上以 @hasDecl 回退到旧匹配器跑同一张表。
- pass-after（probe-55177-after.log）：rc=0 PROBE PASS，46/46（residual=1 为符号链接词法放行例，见残差）。Windows 语义半在 Linux 上经 fsListAllowsFor(windows=true) 实测，非仅静态证据。
- JS 镜像：tools/policy/js-gate.py 4/4 PASS；js_probe_55177.py 对实际嵌入 chunk 6/6（dotdot 拒绝、空 entry 不放行、POSIX 大小写/反斜杠不折叠），js-probe-55177.log。
- Windows 交叉编译门：tools/policy/check-windows-stage.sh（zig 0.17.1）rc=0，windows closure analysis: PASS，win-check.log 留证（checkout_commit 为 checkpoint c88c3e1e、工作树干净）。
- Linux 定向测试（单次上限 570s 内完成）：
  - sa-std-unit no-env：352 pass / 11 fail / 1 crash（364），rc=1；失败名集 12 名与 55142 基线 unit-noenv-fails-norm.txt 逐名完全一致（归一化 " failed:"/" terminated with signal" 后缀后 diff 空，FAILSET_IDENTICAL），新增 0、消失 0。crash 为基线内 pty 例的形态变体，同名。
  - sa-std-unit SA_POLICY_ALLOW_ALL=1：rc=0，error 行 0，364/364 全绿口径不变（合法 allow-all 不变）。
- checkpoint 纪律：diff 一出现先提交 c88c3e1e（unproven）再跑探针/交叉编译/unit，验证后终版提交（含本 RESULT）。

## 未验项（明说）
- Windows 运行时未验：本机无 wine/Windows 主机。Windows 语义半有 Linux 上显式变体的运行时探针 + 交叉编译分析 PASS；Windows 构建实际走 windows=true 分支、denial 实际回 10、allow-all 实际放行，待 Windows 主机/wine 复验。
- 符号链接绕过未在本段关闭：归一化是词法层，grant 内符号链接指向 grant 外仍放行（探针 residual 例实证）。关闭它需要采集层 bound-object 化（Linux fs_read_scope 的 openat2 模式推广到全部 fs 入口 + Windows 等价物），属架构/新规则裁定，54911 已登记「经链逃逸另段裁定」；本段不假装词法归一化能解，登记残差待 muse 裁定。

## 残差登记（未做）
- 符号链接经链逃逸（上条）：词法门控固有面。
- run 类别程序路径仍精确匹配未归一化（大小写/斜杠/.exe/相对形态误拒，无前缀绕过面）；env 键名同。
- fs_read_scope bound 层 label/suffix 仍字节匹配：`..` 已被 saneLabel fail-closed，`./`、`//` 形态在 bound 层误拒，未与本段归一化对齐。
- resourceKey/token/audit 仍用原始路径形态：为一种形态铸的 token 不覆盖归一化等价形态（fail-closed）。
- Windows 尾点/尾空格组件剥离、ADS 冒号流、8.3 短名、非 ASCII 大小写折叠（NTFS upcase 表）未做：均为误拒方向或需平台表，登记待裁定。
- UNC share 根处 `..` 保守判无效（可能误拒极端形态，fail-closed）；盘符相对路径依赖 per-drive cwd，锚点已隔离但语义固有。
- surface-ledger 中相关行状态未刷新（基点既有 evidence 过期，前段已登记），待 ledger 刷新段。

## 提交与待代推
- 分支 policy-path-normalize-55177，checkpoint c88c3e1e + 终版提交见汇报；推盒内 origin /media/vdb/ruili/51062/sci-work 并 ls-remote 回读。
- bundle 落 /media/vdb/ruili/55177/（prerequisite d38195f8）。
- ruili 无 GitHub 合规凭证，未推 GitHub，待 muse 代推整链 …→55142→本段。
