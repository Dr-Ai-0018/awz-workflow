# 验证指南

何时读：改代码、生成器或验证行为之前。

先找项目已有的 README、scripts 和 test/lint/typecheck/build 入口，选最小有效验证。不为跑检查生成项目不需要的 `pyproject.toml`、`package.json` 或配置。Python 优先 `uv`、回退 `venv`；Node 优先 `pnpm`、回退 `npm`。

## 分级

问题优先级 `P0–P3` 描述影响，验证级别 `V0–V3` 描述强度，两者不混用。

| 级别 | 典型改动 | 默认验证 |
| --- | --- | --- |
| `V0` | 文案、注释、格式、无行为配置 | diff review、语法或静态检查 |
| `V1` | 单函数、单模块 | 相关测试文件或最小 smoke |
| `V2` | 跨模块、API、schema、数据流 | 受影响模块 + 必要的 integration/contract check |
| `V3` | 公共核心、安全、并发、持久化、依赖、release | 明确范围的 Full Check |

`DryRun` 回答“会改什么”，不写文件、不建目录、不装依赖；`Smoke` 回答“最小闭环能不能跑”；`Full Check` 回答“能不能交付或合并”。

## 节奏与停止

- 范围基线 → 选最低充分的 V 级 → 单切片实现 → diff review → 一轮 focused 验证 → 停止或交接。
- 每条命令前说明它验证哪个风险。同一代码树、命令和环境已通过就不重跑；review、换 Agent、格式化都不是理由。
- 只有失败、相关代码变化、新风险或明确 gate 才进下一轮。full suite、E2E、UI test、benchmark、长时间 build 需用户要求或项目 gate；V3 只提高评估等级，不自动授权昂贵验证，先报告成本。
- 环境失败只做一次针对性诊断和一次合理 fallback，然后报告 blocker。

## 环境与文本写入

- 首次构建或环境变化时，探测 OS、实际 shell executable/version、编码/行尾、runtime/package manager 和验证入口，有效事实写进 `docs/references/README.md`。
- PowerShell、cmd、Bash 的引号和转义不互相照搬；Windows PowerShell 5.1 与 PowerShell 7 的默认编码可能不同。
- 多行文本优先结构化 edit/patch；经 shell 写入后立即回读字符、编码和行尾。生成器加文件尾或字节级断言。

## 用户入口

用户可见功能交付前确认：README、`--help` 或主菜单能找到它；文档里的入口和名称与实现一致；smoke 从用户实际入口进入；交互覆盖取消、错误和结果回看。未接入主入口的能力标为内部或未完成。

## 产物与交接

- 一次性输出放 `temp/smoke-<timestamp>/`、`temp/dryrun-<timestamp>/` 或 `temp/output/`，不写到项目外。
- 交接写明验证级别、命令、结果、未验证项及原因、后续建议；不要只说“测试通过”。
- 前端浏览器验收见 `frontend/responsive-and-verification.md`。
