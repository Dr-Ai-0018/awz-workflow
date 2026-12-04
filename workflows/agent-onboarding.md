# AWZ 仓库 Agent 路由

何时读：在 AWZ Workflow 仓库本身工作，需要知道该读哪份文档时。

AWZ 自身也按通用规则开发：启动流程、规划和阶段收口见 `templates/project/agent-onboarding.md`，各类细则见 `templates/project/guides/`。本仓库 ignored 的 `docs/agent-room/` 同样保存 status、reviews 和 handoffs，`docs/plans/` 保存主 checklist。

## 按任务读

| 任务 | 读 |
| --- | --- |
| 改初始化器、模板或 refresh | `workflows/project-initialization.md`、`templates/project/guides/verification.md` |
| Reference Library | `workflows/reference-library.md` |
| 控制中心 TUI | `workflows/tui.md` |
| release 包、Ubuntu/VPS | `workflows/release-and-vps.md` |
| 改规则文档本身 | `requirements/design-principles.md` |
| 其他开发任务 | `templates/project/agent-onboarding.md` 路由表指向的 `templates/project/guides/` 文件 |

## 改模板时注意

- 受管模板由 `scripts/project_refresh/core.py` 的 `MANAGED_TEMPLATES` 刷新到已有项目；`guides/collaboration.md`、`guides/frontend.md`、status 和 references 归项目所有，refresh 不覆盖。把项目自有文件改成受管，会让已定制的旧项目在 refresh 时整体判冲突。
- 新增或删除模板要同时改 `init-project.ps1`、`init-project.sh`、`MANAGED_TEMPLATES` 和对应 smoke。
