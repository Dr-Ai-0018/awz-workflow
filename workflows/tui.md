# TUI 与 CLI 工作流

本文件定义 AWZ Workflow 的终端交互入口。TUI 是初始化器、Reference Library 和安全 refresh 核心之上的轻量编排层，不直接拥有业务数据写入或文件覆盖权限。

## 入口

Windows：

```powershell
.\scripts\awz.bat
.\scripts\awz.ps1
```

从其他目录使用绝对路径时：

```powershell
& 'E:\Project\AWZ Workflow\scripts\awz.bat'
& 'E:\Project\AWZ Workflow\scripts\awz.ps1'
```

不能省略 `&` 或路径两侧的引号，否则 PowerShell 会把空格后的内容拆成另一条命令。

Ubuntu/POSIX：

```bash
bash scripts/awz.sh
```

POSIX TUI 应在 Ubuntu、Linux 或 Windows Terminal 的 WSL profile 内运行。从 Windows PowerShell 跨宿主直接调用 `bash scripts/awz.sh` 时，`wsl.exe` 的输出转码可能让中文显示为乱码；Windows 会话应使用 `awz.bat` / `awz.ps1`，这不影响 POSIX 脚本在 UTF-8 终端中的行为。

`awz.bat` 只选择 `pwsh` 或 Windows PowerShell，并把参数转交给 `awz.ps1`。`awz.ps1` 与 `awz.sh` 负责交互；真实初始化、Reference 数据读取和 refresh 扫描仍分别由对应底层脚本完成。

## 平台范围

会话状态（SessionState、requestId/作用域校验、active plan）、adapter 契约校验和单级返回的表单草稿只在 Windows `awz.ps1` 实现。POSIX `awz.sh` 保持 `v0.3.0` 的交互行为；DryRun、planHash、确认词和 transaction 由共享核心执行，两端安全边界一致，但 POSIX 没有上述会话层保护。POSIX 对齐与真实 PTY 验收一起做，不把 Windows 证据当作跨平台完成。

## Windows 实现分层

Windows 的阶段面板、中文宽度计算、编号选择与预览呈现集中在 `scripts/lib/AwzTui.psm1`；`awz.ps1` 只保留流程编排与底层初始化器调用，避免继续膨胀成单文件应用。

Windows 的 Reference/refresh JSON 调用统一经过 `scripts/lib/AwzCore.psm1`：只执行固定脚本和允许的动作/参数，使用参数数组；refresh 只允许目标目录 DryRun。返回结果须通过 schemaVersion、operation、dryRun、进程与 JSON exitCode 一致性、blocker 数组和 transaction 状态/计数校验。非法 JSON 或不可信契约进入错误路径，不能据此宣称写入成功。Reference planHash 原值传递，不在 TUI 中重算。

非零退出码与写入结果分别处理：Doctor exit 1、refresh conflict exit 2 和 context 已写入但必需引用不可用的 exit 1 都保留真实结构化结果。事务计数只与核心实际返回的计划核对；核心失败时没有返回计划，不推测完整 action 总数。

Windows 的生产 JSON 入口始终附带 SessionState，每次调用生成独立 requestId，结果写回前核对 requestId 与 scopeFingerprint。项目、Reference root、`AWZ_CONFIG_DIR` 或 `AWZ_REFERENCE_ROOT` 的作用域变化会使未消费的旧计划 stale，并清除旧作用域结果。root 从已校验核心结果观察，TUI 不另读机器配置；当前调用仍为同步执行，没有引入后台任务。

Reference/configure 的 DryRun 把核心 planHash 和原参数身份保存为 active plan。blocker 或调用方不接受的退出码不能产生 ready 计划；B/Q/EOF 取消使计划 stale。apply 必须匹配预览的参数、作用域和原 planHash，且在 dispatch 前标记 consumed；异常、非法 JSON 或结果未知都不会恢复 ready，必须重新 DryRun。磁盘/配置的外部变化仍由核心重算 planHash 拒绝，SessionState 不替代核心安全校验。

## 控制中心

Windows 与 POSIX 默认主菜单语义一致：

1. `创建新项目`：进入 New 初始化子流程；
2. `接入已有项目`：进入 Existing 初始化子流程；
3. `Reference Library`：读取结构化 JSON，展示全局条目列表、详情、本地 repo 状态和项目 mapping；
4. `安全刷新检查`：要求项目路径，只运行 `refresh --dry-run --json`；
5. `Doctor`：展示 reference root、配置来源、条目状态和离线问题；
6. `Q`：退出控制中心；子页面使用 `B` 返回。

Windows 返回语义：菜单返回后打开到上次选择所在的页，并在该项旁标记 `‹ 上次选择`。初始化向导与 Reference 写入表单的 `:back` 只退一个字段，日志、预览与确认页的 `B` 回到最后一个字段（已有项目为策略页），已输入内容保留；离开表单后草稿清除。POSIX 尚未对齐。

当前控制中心的全局 Reference 浏览、项目 mapping 与 Doctor 页面只读，refresh 页面不会提供 apply。`配置 Reference root`、项目 `map/unmap/context`、Reference `add`、fast-forward `update`、`unregister`、`trash` 与 `restore` 已接入统一的 DryRun、planHash、明确确认和 transaction 保护。永久 `purge` 尚未开放。

## Windows 初始化子流程

`awz.bat` 默认用 `-NoProfile` 启动 PowerShell；从控制中心选择 New 或 Existing 后进入分步初始化子流程。它提供：

1. 编号选择新项目或已有项目模式；
2. 分步输入目标目录、项目名和 License owner；输入阶段使用 PowerShell 原生单行编辑，支持粘贴路径；
3. 已有项目刷新策略选择；
4. 强制 DryRun 与实际应用日志视图；日志分页且等待明确输入后离开，输出仍可通过终端原生滚动回看；
5. Existing + Force 的 `APPLY` 明文确认；
6. 执行中、完成和错误状态页面；
7. 中文等宽布局、emoji grapheme 安全裁剪和 44–108 列自适应 frame；更窄窗口优先保持边框完整并截断长内容。

输入 `1` / `2` 选择模式；输入 `A` 应用预览计划，输入 `B` 返回控制中心，输入 `Q` 退出，输入 `H` 或 `?` 查看当前步骤帮助。已有项目且刷新 AWZ 文件时，必须输入大写 `APPLY`；脚本化调用则需要同时显式给出 Existing、Force 和 Yes。不要在输入阶段逐键重绘整个终端页面，这会在 ConPTY/Windows Terminal 环境造成残影或错位。

终端不支持 `ReadKey`、输入被重定向或需要传统提示时，可以使用：

```powershell
.\scripts\awz.ps1 -Classic
```

交互输入流被关闭时，Windows/POSIX 控制中心必须安全退出，不得把 EOF 当作空字符串继续执行或触发 null error。

视觉契约可以在不进入交互状态机时渲染：

```powershell
.\scripts\awz.ps1 -RenderDemo
```

POSIX `awz.sh` 已对齐五项主菜单、Reference 全局列表/详情、项目 mapping、Doctor 与 refresh DryRun 语义；初始化仍使用行式引导，不在两种 shell 中复制底层业务逻辑，也不把逐键全屏重绘作为目标。

## 安全不变量

- TUI 不能跳过底层初始化器的目标类型、非空目录、模式或 force 检查。
- `-Yes` / `--yes` 只能跳过人工确认，不能跳过 DryRun。
- DryRun 失败时不能进入执行阶段。
- TUI 不直接复制模板、创建目录或运行 `git init`。
- TUI 不直接读取或拼接 catalog 文件；只消费 Reference Library 的结构化 JSON。
- Reference 与 Doctor 页面不得写配置、catalog、mapping 或 repo；refresh 检查不得 apply 或生成 manifest。
- check-update 会联网访问 origin，并把远端提交取到检查专用 ref `refs/awz/check-update/<id>`；不改工作树、catalog 或当前分支，界面不得把它说成零写入。
- update 只允许 fast-forward；dirty、detached、diverged 或 DryRun 后状态变化时必须拒绝执行。
- unregister 保留 clone；trash 保留 repo（包括 dirty 修改）和恢复 manifest；restore 不得覆盖任何既有目标。
- 永久 purge 未完成独立 review 前，TUI 不提供等价入口或手工删除捷径。
- Existing 模式仍永久保护项目自有的 `.gitignore`、`.env.example`、`README.md` 和 `LICENSE`。
- 登录、密钥、环境变量或技术栈配置不在 v1 TUI 中自动推断或写入。

## 脚本化调用

PowerShell：

```powershell
.\scripts\awz.ps1 `
  -Action init `
  -TargetPath 'E:\Project\Example' `
  -ProjectName 'Example' `
  -Mode New `
  -DryRunOnly

.\scripts\awz.ps1 `
  -Action init `
  -TargetPath 'E:\Project\Example' `
  -ProjectName 'Example' `
  -Mode New `
  -Yes
```

POSIX：

```bash
bash scripts/awz.sh \
  --action init \
  --target "$HOME/projects/example" \
  --name "Example" \
  --mode new \
  --dry-run-only

bash scripts/awz.sh \
  --action init \
  --target "$HOME/projects/example" \
  --name "Example" \
  --mode new \
  --yes
```

## 验证

Windows adapter 的 focused contract tests（不执行核心进程、不访问真实配置或网络）：

```powershell
.\scripts\tests\test-awz-core.ps1
.\scripts\tests\test-awz-session.ps1
```

Windows TUI smoke 通过生产 JSON 入口验证 Reference/refresh，并在隔离项目补充 context 非零但实际已写的回执检查：

```powershell
.\scripts\smoke-awz-tui.ps1
```

```bash
bash scripts/smoke-awz-tui.sh
```

两端 smoke 必须验证：

- help 可用；
- DryRunOnly 不创建目标；
- 确认执行后创建完整基线和 `.git/`；
- 默认模式拒绝非空目标；
- 被拒绝目标不出现新增模板文件；
- Windows BAT 参数转发可用；
- Windows 控制中心 frame 包含五项入口、完整边框、步骤栏、编号选择与明确输入提示；
- 两端使用隔离配置验证 Reference list、Doctor 和 refresh DryRun，且不接触真实 Reference Library、不生成 refresh manifest；
- 两端使用隔离项目验证项目 mapping 的 mapped/unresolved、purpose 和 required 状态，且不生成 context；
- 两端 lifecycle 入口使用结构化 DryRun 与精确确认词；restore 冲突时不移动任何文件；
- PowerShell 5.1/7 对 48 列 frame、中文、ZWJ emoji、国旗 emoji、长 Unicode 路径和关闭输入流保持一致；
- 测试结束后没有临时残留。

## 后续演进

TUI 后续按独立、可恢复的 lifecycle 扩展：

1. 已完成配置、add、map/unmap、context、check-update 与 fast-forward update 的跨平台安全写入流程；
2. 已完成 unregister、trash 与 restore：映射占用、manifest、canonical 路径和覆盖冲突均由底层核心校验；
3. purge 最后开放：必须使用独立计划、强确认和不可恢复风险说明，不复用普通删除确认；
4. 环境 Doctor：检查 Git、PowerShell/Bash、uv、pnpm 等能力，只报告不安装；
5. 技术栈初始化：仅在用户明确选择 Python/Node 等类型后调用独立脚手架，不并入通用 init。

新增 action 不能扩大 `init` 权限，也不能通过交互层绕开底层脚本的安全边界。
