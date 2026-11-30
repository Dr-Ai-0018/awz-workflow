# 本地 docs/ 导航

`docs/` 默认被 git 忽略，是本地项目知识与协作工作台。进入后先按内容寿命选择位置，不要把所有东西都塞进 `agent-room/`。

```text
docs/
├─ references/
│  ├─ README.md                 # 稳定项目背景、约束和资料索引
│  └─ reference-context.md      # Reference Library 生成，可再生
├─ agent-room/
│  ├─ onboarding.md             # 任务到 guide 的路由
│  ├─ status.md                 # 当前阶段与 owner 快照
│  ├─ room.ndjson               # append-only 协作时间线
│  ├─ room-ledger.py            # 时间线唯一写入入口
│  ├─ guides/
│  ├─ handoffs/
│  ├─ reviews/
│  ├─ decisions/
│  │  └─ decisions.md           # 决策日志，重大取舍另开完整记录
│  └─ notes/
└─ plans/
   ├─ checklist.template.md     # 主 checklist 模板（四层时间线）
   ├─ checklists/               # 阶段子清单，按需创建
   └─ idea-pool.md              # 想法池
```

## 放置规则

- “这个项目长期是什么、为什么这样、结论来自哪里”：`references/`。
- “现在谁在做什么、哪里卡住”：`agent-room/status.md`。
- “本轮任务怎么推进”：status 只指向一个主 checklist；阶段子清单放 `plans/checklists/` 并反向链接主清单，专项 review 放 `agent-room/reviews/`。写法见 `agent-room/guides/planning.md`。
- “突然冒出的想法”：当场完整记进 `plans/idea-pool.md`。
- “为什么这样定”：追加到 `agent-room/decisions/decisions.md`。
- “Agent 之间需要追溯的消息”：通过 `room-ledger.py` 追加到 `room.ndjson`。
- “可清理的大文件或生成物”：放 `temp/`，只在这里留下索引。

## 持久化边界

`docs/` 是本地层。稳定结论若需要跨机器或跨成员共享，应提升到代码、README、正式文档、ADR、issue 或 PR。不要在 references、status、handoff 和 notes 中维护同一事实的多个副本。

可选结构，按需创建：

- 私有资料需要版本管理时，可以在 `docs/` 的子目录（如 `plans/`）单独建本地 git 仓库，从不推送、不加 remote；主仓库仍忽略整个 `docs/`。
- 项目核心设计需要公开时，放仓库根目录 `design/`，用规范化说明文字；提交前检查不出现 AI 协作内容、人名、机器代号或真实地址。
