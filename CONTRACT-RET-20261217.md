# CONTRACT-RET-20261217 ret 与返回值绑定最小形态

依据：CB135 §1.1 `@ensures(Q)` 用保留名 `ret` 指代普通返回值；
muse 57959 派单，基线 9ea219f0（contract-attr-20261217）。
strict 子集边界与暂定码 PSA-E21xx 不变，no expansion。

## 形态

- ensures（contract_requires 通道，属性行与程序化等价入口）中
  出现主体 `ret` 时，discharge 逐 return 点进行：每点在 subject
  失效扫描之后签发绑定事实 `ret == <返回操作数>`，再 discharge
  全部 requires。ensures 谓词由此对真实返回值判定。
- 可绑返回操作数：普通名字（可带 move 前缀 `^`）或整数常量。
  无操作数、借用、表达式、多值返回：子集外，OutsideSubset
  E2103 响亮拒绝。ensures 含 ret 但无 return 点：同样 E2103。
- 返回值违反 ensures：PostconditionUnproven E2101（SB-07 形态）。
- `ret` 出现在 requires 中维持 PreconditionUnproven E2100
  （SB-04，属性层既有）。
- 绑定事实与程序化 ret 事实矛盾：E2100；绑定常量超宽：E2111
  不截断。body 变异 subject 后返回该名：入口事实已失效
  （E2108 语义不变），绑定 ret 为出口值，无事实可证 ensures
  时 E2101。
- 无 ret 的 requires、无属性：零行为变化。

## 实现落点

verifier free_annotated_slice checkContract：分离含 ret 的
requires，扫 `.return_` 指令逐点调用 checkContractOnce
（原 registry 流程 + 失效后签发 ret 绑定事实）。

## 登记残差

- return 名操作数除非该名同时出现在属性行中，否则基线 body
  验证 panic（armReturn union 字段访问，
  verify_body_arms_call_return.zig:313；参数直返、普通 body 绑定名
  返回均复现，属性行含该名则可达 contract 层），contract 检查
  之前发生，属 body 层缺陷，本段不修；参数入口事实经 ret 传递
  的探针待该修复后补。绑定实现本身支持名字操作数。
- 多函数时属性全局合并、return 扫全指令流逐点 discharge
  （保守，可能误拒不误收），与 contract-attr 全局合并一致。
- 失效扫描为全 body（return 点之后变异亦失效），保守登记。
- 暂定码 PSA-E21xx / SA-VER-003 待裁定；别名/借用写穿不在本段。
