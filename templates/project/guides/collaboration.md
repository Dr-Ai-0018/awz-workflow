# Agent 协作配置

本文件由项目维护：选择当前协作策略并填写参与者。不按模型品牌预设职责；先看实际参与的 Agent、harness、工具权限和已验证能力，再分配 owner。参与者变化时切换策略，并同步 `status.md`。

## 当前配置

- Agent 数量：`[待填写]`
- 当前策略：`[single / pair / triad / team]`
- 选择依据：`[任务风险、能力互补、可用工具、并发需求]`
- 切换条件：`[何时增减 Agent 或调整角色]`

以下模式只激活一项，并填写该项中的 `[]`。

## [ ] 单 Agent

- Agent / model / harness：`[]`

全流程负责，不因只有一个 Agent 降低验收标准。能调思考深度时：检索和明确小改用浅，普通实现和 review 用中，架构、高风险变更和不可逆决策用深。

## [ ] 双 Agent

- Agent A：`[]`；owner：`[]`
- Agent B：`[]`；owner：`[]`
- 协作形态：`[实现 + review / backend + frontend / 调研 + 落地 / 其他]`

按能力互补和任务边界分工，不按模型名称分工。

## [ ] 三 Agent

- Agent A：`[]`；Agent B：`[]`；Agent C：`[]`；各自角色：`[]`
- 协作形态：`[主导 + 实现 + 独立 review / backend + frontend + integration / 调研 + 实现 + 验证]`

形成闭环，不把同一任务复制三份：明确谁收敛方案、谁拥有实现、谁做独立验证。

## [ ] 四个及以上 Agent

- Lead / coordinator：`[]`；Domain owners：`[]`；Independent verifier：`[]`；并发上限：`[]`

一名 lead 维护目标、contract 和合并顺序；其余按模块拥有切片；至少一名 verifier 不参与被审改动。不让所有 Agent 通读全部材料或同时编辑同一范围。

## 规则

- 每个切片只有一个 owner；`status.md` 的 owner 状态用 `editing`、`waiting`、`reviewing`、`done`，越界先交接，完成后释放。
- Agent 变化时：更新本文件和 status 的 owner，写清已完成验证、未覆盖风险和接收方；已有可靠证据的工作不重做。增加 Agent 不扩大已有授权。
- 与用户设计时：先讲机制和默认前提，再给规则；不成熟的想法也摆出来；用户没听懂就换例子或小图；用户说“还在想”就停下等，不擅自压成二选一。
- 开工前可以把设计送外部 Agent 盲审一次，只找阻塞项和内部矛盾，不推翻已拍板的决定。
