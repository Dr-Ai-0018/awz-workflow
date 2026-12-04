# Changelog

本文件记录 AWZ Workflow 对使用者有影响的变更。版本号以 `VERSION` 为唯一来源。

格式参考 Keep a Changelog，并使用语义化版本号。

## [Unreleased]

## [0.4.0] - 2026-12-03

### Changed

- Windows 控制中心的 Reference/refresh JSON 调用接入固定 adapter，校验请求身份字段、退出码、计划和事务计数；保留合法非零结果与核心 planHash，拒绝任意脚本、未允许参数及 refresh apply。
- Windows JSON 调用绑定会话请求与作用域：项目/root 或参数变化后旧计划失效；Reference/configure apply 在 dispatch 前消费计划，取消、blocker、重复提交和晚到旧结果不能绕过会话检查，失败后须重新 DryRun。
- Windows 控制中心菜单返回后回到上次选择所在页并标记；Reference 新增、配置、映射与登记生命周期表单改为单级返回，预览页 B 回到最后一个字段并保留已输入内容，不同动作的 id 不互相预填。
- Windows 初始化向导与 Reference update 并入同一套表单草稿：已有项目的预览与高风险确认返回策略页，策略页支持 B 返回；update 预览返回 id 输入并保留原值。
- 规则文档收敛为单一来源：通用开发规则只在 `templates/project/guides/` 维护，AWZ 自身也照此执行；删除重复的 `style/` 与 `workflows/` 中的验证、协作、review、room ledger、规划文档，`workflows/` 只保留 AWZ 自身的工具流程。
- `requirements/awz-workflow-v0.1.md` 改写为 `requirements/design-principles.md`，只保留定位、规则文档写法、协作观、公开与私有和例外机制。
- 项目 `AGENTS.md`、onboarding 和 guides 去重瘦身：硬规则只在 `AGENTS.md`，启动流程与规划只在 onboarding，目录职责只在 `docs/README.md`。
- 从其他项目讨论中提炼的规范压缩为通用原则：自主 commit、push/tag 须明确授权；公开与私有隔离；先打通最小完整链路；便宜的保护先做、推测性加固看证据；缺失值不补零；最小权限与外部工具核验；一份主 checklist 滚动细化；评审按问题层转述。
- 发布包不再包含 `style/`。

### Fixed

- Reference 更新检查在 Windows/POSIX 界面与核心帮助中如实说明会联网访问 origin，并把远端提交取到检查专用 ref；不再称为只读。
- Windows 初始化日志标注为初始化器原始输出；执行阶段出错显示“结果未知、可能已部分写入”，不再显示“操作未执行”。
- Windows PowerShell 5.1 下 `reference-library.ps1` 与 `refresh-project.ps1` 不再把被 `2>&1` 捕获的核心 stderr 变成 PowerShell 终止错误，调用方能拿到真实退出码。
- refresh 比较受管模板前统一 CRLF/LF：只有换行不同的文件判为 unchanged/adopt，不再误报 update 或让无 manifest 的项目整体冲突；旧版按原始字节记录的 manifest 仍能正确比对。

### Notes

- 会话状态、adapter 结果校验和单级返回草稿只在 Windows 控制中心；POSIX `awz.sh` 保持 `v0.3.0` 交互行为，DryRun、planHash、确认词和 transaction 仍由共享核心保证。

### Verified

- Windows PowerShell 7 与 5.1：adapter、session、navigation 测试（51/76/41 条断言）与 safety、init、TUI、Reference、refresh smoke 全部通过。
- Windows 与 Ubuntu 22.04（WSL2 干净 clone）：26 项 Python 测试与 room ledger smoke 通过；Ubuntu 另通过 safety、init、TUI、Reference、refresh smoke。

## [0.3.0] - 2026-09-11

### Added

- append-only room ledger：受锁追加、递增序号、UTC/唯一 ID、SHA-256 链和跨平台 smoke 覆盖。
- Windows 与 POSIX 的初始化器轻量回归 smoke 脚本。
- Windows `init-project.bat` 快捷入口，复用 PowerShell 核心实现并为后续交互入口保留稳定参数层。
- Windows `awz.bat` / `awz.ps1` 与 POSIX `awz.sh` 终端交互入口。
- TUI 的强制 DryRun、确认执行、脚本化参数和跨平台 smoke 覆盖。
- Reference Library 的项目映射、离线状态检查、结构化 plan/result 和跨平台管理入口。
- Reference Library 写操作的持久 transaction 记录、逐 action 完成状态、失败恢复信息和敏感 URL 脱敏。
- Reference Library transaction 与 JSON apply contract 的无网络隔离测试。
- 基于本地 manifest 的独立项目 `refresh`：逐文件 ownership/hash 分类、stale plan 拒绝、冲突整体阻止和覆盖前备份。
- Windows/POSIX refresh 包装器、隔离 fixture 与跨平台 smoke。
- Windows/POSIX AWZ 控制中心主菜单，以及结构化 Reference 列表/详情、项目 mapping、只读 Doctor 和 refresh DryRun 页面。
- Reference `add`、check-update、fast-forward update、unregister、trash 与 restore 的跨平台控制中心入口；所有写入统一使用 DryRun、planHash、精确确认和 transaction。
- trash/restore 可恢复生命周期：保留 dirty clone、阻止映射占用与目标覆盖，并归档 restored manifest。
- 初始化输入与预览步骤统一支持 B 返回、Q 退出和 H/? 帮助，保持原生单行编辑与 DryRun 安全边界。
- Reference root 配置接入跨平台 TUI：DryRun 预览、planHash 绑定 apply 与 transaction 结果页。
- 项目 mapping lifecycle 接入跨平台 TUI：map、unmap、context 均先预览，按 planHash 应用并展示 transaction 状态；unmap 不删除全局 clone。
- 初始化项目新增统一的 `docs/references/` 背景与资料入口，Reference Library context 同目录生成。
- Agent 协作规则支持单 Agent、双 Agent、三 Agent 与四个以上团队按实际 model/harness 能力动态选择策略。
- 以语义边界触发的阶段收口与恢复链，不依赖 token 阈值或 Harness compaction。

### Fixed

- Existing 初始化预览使用明确 apply token，避免 PowerShell 类型转换把确认结果误判为退出；DryRun 与 Apply 的全部输出流都会被捕获并保留。
- Windows 与 POSIX smoke 的递归清理统一通过 guarded cleanup helper，拒绝空路径、文件系统根、用户目录、仓库根、越界路径、路径穿越和错误目录身份。
- PowerShell 初始化器不再给已带文件尾换行的渲染模板额外追加 CRLF，避免 README、LICENSE 和 status 出现尾部空白行。
- 初始化器在写入前校验目标类型、工作流源码目录和 `git` 前置条件，避免失败时留下半成品目录。
- 新项目 README 不再预置尚未选择技术栈时必然失败的 Python/Node 命令。
- 默认新项目初始化拒绝非空目录，避免把 AWZ 文件混入同名旧项目。
- `Force` 不能再绕过新项目安全检查，已有项目接入必须显式选择对应模式。
- 已有项目模式即使使用 `Force` 也会保留项目自有的 `.gitignore`、`.env.example`、`README.md` 和 `LICENSE`。
- Reference Library 的计划 hash 绑定 validated inputs，损坏 Git 目录不再误判为健康仓库，所有可展示 URL 均拒绝凭据。
- Release 打包会排除 Python `__pycache__`、`.pyc` 与 `.pyo` 本机缓存。
- Release staging 只接受 Git tracked 文件，避免 ignored `.env`、日志或本机状态被整目录复制进分发包。
- Release 包直接归档 committed `HEAD` 的 tracked blobs，避免 Windows/POSIX checkout 行尾转换导致同一 commit 产生不同 payload。
- Release 包使用固定 gzip header 与 stored DEFLATE blocks，避免不同 zlib 版本把相同 tar 压缩成不同字节。
- `Existing -Force` 不再覆盖项目持续维护的 references、status 与协作策略配置。
- TUI 在 44–108 列窗口中保持完整 frame，并按 grapheme 安全处理中文、ZWJ emoji、国旗 emoji 和变体选择符。
- Windows/POSIX 控制中心在输入流关闭或用户取消时安全退出，不再触发 null error 或产生目标文件。

### Changed

- 验证流程按 `V0`–`V3` 风险等级选择最低充分检查；合并与正式发布仍执行项目定义的 release gate。
- 初始化模板补充破坏性文件操作边界，并要求清理 helper 先通过负向 safety smoke，再验证真实调用方。
- 项目首次构建与多步骤任务默认采用“环境探测 → 必要事实沉淀 → 主 checklist → 实现”，并明确插入请求不自动替换主线。
- 精简发布工作流中的历史实施叙述，改为当前发布基线与后续发布流程。
- 收敛初始化项目的 `AGENTS.md` 为硬规则和阅读路由，详细工具、架构与前端规则按需从 guides 加载。
- 初始化 README 改为中英文项目占位骨架，不再暴露 AWZ、Agent 工作区或未选择的工具链；真实项目需求可完整重写。
- 新人恢复链改为先读 status 再按指针挂载 references、review、plan 和专题规则；文件搜索拆为独立按需 guide。
- PowerShell 与 POSIX 初始化器统一为 `New`/`Existing` 双模式，并在首次写入前校验完整模板集。
- Windows TUI 收敛为编号选择与原生单行输入的分步终端向导，保留 DryRun、危险确认、完整日志和完成/错误页面。
- 原初始化向导升级为统一控制中心；Reference 读写生命周期由共享 CLI 核心校验，TUI 只负责结构化预览、确认和结果呈现。
- status 与 handoff 模板补充验证事实、当前有效状态、Git 状态和恢复入口。

### Verified

- Windows PowerShell 5.1/7 完整 TUI smoke、48 列 frame、长 Unicode 路径、取消不落盘和真实 ConPTY 退出。
- Ubuntu/POSIX 隔离环境 Python 20 tests 与 TUI smoke，覆盖 Reference lifecycle、长 Unicode 路径、EOF 与取消流程。
- Windows/POSIX 从同一 commit 生成的 release 包逐文件 SHA-256 完全一致。

## [0.2.0] - 2026-07-12

### Added

- Ubuntu/POSIX 初始化入口 `scripts/init-project.sh`。
- Windows 与 POSIX 的 release 打包入口。
- 可用于 VPS 的版本包、验证和回退基线。

### Verified

- Windows PowerShell 的 dry-run、真实初始化、隔离解压初始化与默认打包。
- Ubuntu VPS 的 dry-run、真实初始化、重复运行保护、参数报错与解压隔离初始化。
- release 包不包含 `.git`、`docs/`、`temp/`、`dist/` 等本地开发产物。

## [0.1.0]

### Added

- Windows PowerShell 项目初始化器。
- 本地 ignored Agent 协作区与分层指导模板。
- DryRun、仓库卫生、验证、Git、架构与前端基线。
