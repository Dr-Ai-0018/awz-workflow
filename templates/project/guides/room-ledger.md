# Room 追加日志指南

何时读：要写共享时间线 `docs/agent-room/room.ndjson` 时。`status.md` 是可更新的当前快照；`room.ndjson` 是只追加的时间线，不能当普通 Markdown 编辑。

## 写入规则

- 新记录只能通过 `docs/agent-room/room-ledger.py append` 写入；工具持锁分配序号、UTC 时间、唯一 ID 和 SHA-256 链，并确认记录位于 EOF。
- 旧记录不得移动、删除或原地修改；修正只能追加 `kind=amend --ref <原记录 ID>`。
- `verify` 失败时停止写入并报告，不猜位置、不覆盖。`---` 只是视觉分隔，不能作为写入锚点。
- 长正文用 `--body-file`，不要把多行正文塞进单行参数。
- 哈希链能发现误改、重排和截断，但防不住有文件写权限的恶意管理员。

## 常用命令

```text
python docs/agent-room/room-ledger.py append --writer codex --kind handoff --body-file temp/handoff.md
python docs/agent-room/room-ledger.py verify
python docs/agent-room/room-ledger.py tail --count 10
```

`chat.md`、`handoff.md` 等旧式单文件时间线迁移后冻结为历史，追加一条 `kind=import` 说明来源即可。稳定结论提升到正式文档、ADR、issue 或 PR。
