# 本地 docs/ 导航

`docs/` 默认被 git 忽略，是本地项目知识与协作区。按内容寿命选位置，不要都塞进 `agent-room/`。

```text
docs/
├─ references/
│  ├─ README.md            # 稳定背景、约束和资料索引
│  └─ reference-context.md # Reference Library 生成，可再生
├─ agent-room/
│  ├─ onboarding.md        # 启动流程与任务路由
│  ├─ status.md            # 当前阶段与 owner 快照
│  ├─ room.ndjson          # 只追加的协作时间线
│  ├─ room-ledger.py       # 时间线唯一写入入口
│  ├─ guides/              # 按任务读取的细则
│  ├─ handoffs/
│  ├─ reviews/
│  ├─ decisions/           # decisions.md 日志，按需创建
│  └─ notes/
└─ plans/                  # 主 checklist、checklists/、idea-pool.md，按需创建
```

## 放置规则

- 项目长期是什么、为什么这样、结论来自哪里：`references/`。
- 现在谁在做什么、哪里卡住：`agent-room/status.md`。
- 本轮怎么推进：status 指向的唯一主 checklist；专项 review 放 `agent-room/reviews/`。
- 突然冒出的想法：`plans/idea-pool.md`。为什么这样定：`agent-room/decisions/decisions.md`。
- Agent 之间需要追溯的消息：`room-ledger.py` 追加到 `room.ndjson`。
- 可清理的大文件或生成物：放 `temp/`，这里只留索引。

## 持久化边界

`docs/` 只在本机。需要跨机器或跨成员共享的稳定结论，提升到代码、README、正式文档、ADR、issue 或 PR。同一事实不要在 references、status、handoff 和 notes 里各存一份。

可选：私有资料需要版本管理时，可以在 `docs/` 的子目录单独建本地 git 仓库，不加 remote；核心设计需要公开时放仓库根目录 `design/`，提交前确认没有 AI 协作内容、人名、机器代号或真实地址。
