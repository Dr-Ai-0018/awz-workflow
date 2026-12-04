# Agent Onboarding

何时读：不熟悉项目、开始较大或多步骤任务、换阶段或交接时。进入顺序和硬规则见根目录 `AGENTS.md`；这里只放启动流程、规划和任务路由。

## 项目构建启动顺序

首次构建、已有项目接入或跨多步骤任务时执行；用户明确要求直接处理孤立小事时可以省略。

1. **探测**：真实代码与目录、Git/dirty state、OS 与 shell、编码/行尾、runtime/package manager、已有启动和验证入口。
2. **沉淀**：会影响后续执行的稳定事实写进 `docs/references/README.md`；阶段、owner、范围和阻塞写进 `status.md`。已有且仍有效的不重写。
3. **定主线**：建一份主 checklist，status 只指向它。
4. **实现**：按 checklist 小步推进、验证、回写。

## 主线与插入请求

用户取消或改变目标时及时迁移主线，不用旧计划对抗新决定。其他新消息按插入请求处理，回应后回到主线；与主线冲突或扩大授权的，先说明影响再做。

## 规划

- 主 checklist 放 `docs/plans/`，每个里程碑一行并写验收标准。阶段需要展开时在 `docs/plans/checklists/` 建子清单并链接回主清单；进度只以主清单为准。
- 近期写到可逐项勾选、可验收，远期只写目标和方向；每推进一个阶段，后面的写细一档。涉及远程机器、系统设置、push、tag 的步骤标“需用户确认”。
- 先打通最小但完整的链路，在最常见的环境里跑通，再按实测加宽。
- 冒出的想法当场记进 `docs/plans/idea-pool.md`（按需创建）；当前设计只写当前版本。
- 方案取舍按需追加到 `docs/agent-room/decisions/decisions.md`，每条几行，被推翻的标“已取代”不删；重大取舍用 `decision-record.template.md` 单独记录。

## 按任务继续读

`guides/` 指 `docs/agent-room/guides/`。

| 任务 | 读 |
| --- | --- |
| 仓库整理、初始化接入 | `docs/README.md`、`guides/repository-hygiene.md` |
| 改代码、生成器或验证行为 | `guides/verification.md` |
| 后端、架构、重构、技术选型 | `guides/code-architecture.md` |
| 前端、UI、浏览器预览 | `guides/frontend.md` |
| review、debug、hardening | `guides/review.md` |
| 阻塞、权限、破坏性操作、外部工具 | `guides/blockers-and-safety.md` |
| 多 Agent 协作 | `guides/collaboration.md`、`guides/room-ledger.md`、`docs/agent-room/handoffs/` |
| Git、分支、发布 | `guides/git-workflow.md`；发布再用 `docs/plans/release-checklist.template.md` |
| 第三方源码借鉴 | `docs/references/README.md`、`.awz/references.json`、`docs/references/reference-context.md`（存在时） |
| 跨盘或未知位置找文件 | `guides/file-search.md` |

不机械读取所有文件。同一事实只写一处，其余位置放链接。

## 阶段收口

feature 完成、root cause 确认、关键决策落定、实验结束、换 Agent/会话或切换阶段时收口，不按 token 数触发：

1. 核对真实代码、配置、Git 和验证结果；
2. 更新 `status.md`：阶段、有效状态、未解决项、下一步和恢复入口；已完成项和验证结果写在主 checklist 对应 item 下，不在 status 重复；
3. 只有职责命中时才写 decision、handoff、ledger 或 references。

新会话按 `AGENTS.md` → `README.md` → `status.md` → status 指向的材料 → 当前任务 guide 恢复，不遍历旧聊天。交接时在本项目目录开新会话，prompt 只写阅读顺序、当前阶段和规矩。低风险小改不必制造收口文档。
