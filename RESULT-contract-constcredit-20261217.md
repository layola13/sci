# RESULT contract-constcredit-20261217

contract const-credit expansion 段（muse 59032 派单，用户
2026-12-17 12:42 exact-scope 放行，基线 7993651f
contract-dominator-20261217）。判定：PASS（派单范围：
const-credit 扩面最小面）。

## 提交链

分支 contract-constcredit-20261217 叠 7993651f：checkpoint
872cde50e47bd4022bdee1776739c349ec0a9411（探针先推盒内
origin 回读）→ 实现
014d241259e1679c5abf16de4c7afcc8e8340a98 → 本 RESULT
提交（含 CONTRACT-CONSTCREDIT-20261217.md）。推盒内 origin
/media/vdb/ruili/51062/sci-work，ls-remote 回读一致。未推
GitHub，未提取盒上 token。

## 形态

CONTRACT-CONSTCREDIT-20261217.md（120 行）落段树。信用只给
扫描序可证明的值：可解析常数（字面量，或本扫描内先前平面
赋值绑定且未被 mutation/call 实参使用过的本地名，表按扫描
隔离，信用仍以直行/单路径扫描为门）；add/sub 两可解析常数
算术重建（按 contract 宽度 wrap）；本地常数传递（赋值/
store 来源、ret 返回本地常数时伴 ret 绑定发行 name == const，
直行/单路径为门）；memset 清零覆盖 contract 宽度（i32 4B/
i64 8B，byte 与 len 可解析常数）建立零，非零 byte/短 len
不建立；store/atomic_store 值可带 as <type> 后缀与 atomic
ordering 词，其他尾随垃圾不建立；正 offset 不小于 subject
宽度的 store/atomic_store 写不交叠字节，既不建立也不失效/
taint（main/body 同），重叠与负 offset 维持保守 mutation。
memcpy/memmove 目标不建立（源值非已证常数）。真嵌套、兄弟、
plain @invariant、@invariant(LABEL, P)、enclosing 判定、
call 点、退出/零次迭代全 ensures 义务、线性回退、strict
子集、暂定码不变；无属性无摘要零变化。实现
free_annotated_slice.zig LocalConst 表（mutation 后记录、
mutation/call 实参遗忘）、parseConstOperand/parseConstExpr/
parseStoreValue/writeThroughOffset/disjointOffsetStore，
constWriteValue 扩面 + ret 本地常数发行；直行检测扩至 main
模式（仅门 ret 发行）。实现提交 +350/-36（含文档）。

## 探针

15 例入 contract_probe_root
（contract_constcredit_probe.zig）：add 常数、sub 常数、本地
常数赋值、本地常数 store、本地常数算术、memset 清零建立
零、store as 后缀、ret 经本地常数、不交叠正 offset store
保持 subject 过；短 memset E2101、重叠 offset store
E2108、中间名被改 E2101、算术未知操作数 E2101、memcpy
目标 E2101、sub 至负违反 ensures E2101。fail-before（基线
7993651f）：9 例正例过拒，共 9 FAIL，618/627，基线 612
全过。pass-after 15/15；探针根全集 627/627（612 + 15）。
配方：zig test -lc --dep sio
-Mroot=src/contract_probe_root.zig -Msio=src/sa_io.zig。

## unit / allow-all / Windows

- sa-std-unit no-env：352/364（11 fail + 1 crash），11
  失败名与 dominator 基线逐名 diff 空（fs_watch x2、mysql、
  pty x2、net x4、mkdir_p、open_create_excl；缺 pty echo
  即 crash 项），无新名。日志 unit-noenv.log。
- SA_POLICY_ALLOW_ALL=1：首轮 rc=0 364/364。日志
  unit-allowall.log。
- Windows 交叉 tools/policy/check-windows-stage.sh
  /media/vdb/ruili/contract-constcredit-20261217/windows-work：
  rc=0，windows closure analysis PASS，运行时未验。

## 未尽/登记

- memcpy/memmove 目标不建立（源 pointee 常数不追踪）；
  memset 非零 byte 不建立（复制字节值依宽度/len）。
- 负 offset store 永不证不交叠（store 宽度不解析）；
  不交叠保持只覆盖 store/atomic_store，不含 memset/memcpy
  不交叠目标。
- 算术信用只 add/sub 可解析常数；subject 相对重建
  （n = add n, 1 保界）与其他算子过拒。
- 循环 head 前绑定的本地常数在 preserve/exit 段扫描内
  不可见（表按扫描隔离），环内经其信用过拒。
- 区间包含仍与支配合取必需；支配单独判定精度放宽待
  裁定。
- 回边超四条/try/early_return/panic/超上限/目标不可
  解析维持线性保守扫描，诚实每循环 callee 过拒。
- head 趟入口事实含 @requires 与 ensures/不变式假设；
  requires 谓词涉及 body 改写 subject 时假设 loop 头
  保留，未复核。
- 嵌套 ptr 委托 body 层 memory_leak 先于 contract
  检查。
- 无 body 程序化摘要（外部 callee）E2103 拒绝；外部
  信任面需单独裁定。
- 同名重复摘要对流内第一个 body 复验，call 点亦用
  第一个摘要。
- 裸标量 subject 实参过失效、别名表全指令流一张、
  typed 借用 body 层拒、多函数全局合并保守承前登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定。
- 未推 GitHub，待代推后 ls-remote 回读；不提取盒上
  token。代推队列现十七分支：4472577f、d65e3130、
  9ea219f0、b80032f6、88ea9092、a5b49248、5a14d649、
  ea1dea8e、526689e3、9b08c6ae、dad28c47、d0bfaa8e、
  d55e5e1d、6a62d0b0、f5b222a3、7993651f、本段头。

磁盘：开工可用 25,233,920,000 B，收尾见回报（清自己
缓存）。总判定：PASS（派单范围：const-credit 扩面最小面）。
