# AGENTS.md

本项目遵循 AWZ Workflow。本文件只放始终生效的硬规则；任务细则按 `docs/agent-room/onboarding.md` 的路由按需读取，不一次性加载全部文档。

## 进入项目

先读 `README.md` 和 `docs/agent-room/status.md`，只继续读 status 或当前任务指向的材料。编辑前核对真实代码和 `git status`，不从模板占位或旧 handoff 猜现状。较大或多步骤任务再读 onboarding。

## 硬规则

- 先理解再编辑；改动小步、可 review，不碰无关 dirty files。
- 验证最小充分、focused-first：执行前说明验证哪个风险；同一代码树和命令已通过不重跑；focused 通过后不自动升级 full suite；无法验证时说明原因和风险。细则见 `docs/agent-room/guides/verification.md`。
- 以当前代码、配置、命令输出和用户确认为准，不把旧记录当现状。
- 较大任务只维护一条主线和一份主 checklist；新消息除非明确改变目标，按插入请求处理后回到主线。
- 多行文本优先结构化 edit/patch；经 shell 写入后回读，不混用 PowerShell、cmd、Bash 的转义。
- 不打印、不提交、不完整复述 secret、token、cookie、私有 URL 和真实 `.env`；公开仓库和公开文档不写内网地址、主机名和机器代号。
- 默认不提交 `.codex/`、`.claude/`、`.vscode/`、`AGENTS.md`、`CLAUDE.md`、`docs/`、`temp/`、`.env*`；`.env.example` 可以提交，只放示例值。
- 转述评审或调研时按问题所在层重讲：出了什么事、为什么、怎么改，不贴原话。用户说“以后记得 X”时记下并简短确认。
- 遇到 CAPTCHA、MFA、密码、破坏性操作、大范围重写或新增重型依赖时停下等用户，完整清单见 `docs/agent-room/guides/blockers-and-safety.md`。
- 重要结论不只留在 ignored 本地文档；需要共享时提升到代码、README、正式文档、ADR、issue 或 PR。

## Git

- Agent 可以按 logical change 自主 commit；push、打 tag 和改动远端分支只在用户明确要求时执行。
- 禁止 AI attribution，使用环境已配置的 git 用户名和邮箱。
- commit 格式：`type: 中文一句话概括`，body 用 `1. **关键词**：具体改动点`。

## 信息归属

- `README.md`：公开目标、安装、运行和验证入口。
- `docs/`：本地知识与协作区，各目录职责见 `docs/README.md`；`room.ndjson` 只能用 `room-ledger.py append` 写入。
- `temp/`：可清理的任务产物。
- `.awz/references.json`：可提交的外部源码 reference 映射。涉及第三方源码时先读 `docs/references/README.md`，只按用途和 `readFirst` 定向读取；reference 只提供思路，不自动安装、执行或复制非平凡代码。
