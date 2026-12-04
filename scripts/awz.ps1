param(
    [string]$Action = "",
    [string]$TargetPath = "",
    [string]$ProjectName = "",
    [string]$Owner = "AWZ Workflow contributors",
    [string]$Mode = "",
    [switch]$Force,
    [switch]$Yes,
    [switch]$DryRunOnly,
    [switch]$Classic,
    [switch]$RenderDemo,
    [Alias("h")]
    [switch]$Help
)

$ErrorActionPreference = "Stop"
$tuiModule = Join-Path $PSScriptRoot "lib/AwzTui.psm1"
Import-Module $tuiModule -Force -ErrorAction Stop
$sessionModule = Join-Path $PSScriptRoot "lib/AwzSession.psm1"
Import-Module $sessionModule -Force -ErrorAction Stop
$coreModule = Join-Path $PSScriptRoot "lib/AwzCore.psm1"
Import-Module $coreModule -Force -ErrorAction Stop
$script:AwzSession = New-AwzSessionState

function Show-Usage {
    @"
AWZ Workflow Terminal Control Center

Interactive control center:
  .\scripts\awz.bat
  .\scripts\awz.ps1

Classic prompt fallback:
  .\scripts\awz.ps1 -Classic

Scriptable:
  .\scripts\awz.ps1 -Action init -TargetPath <path> [options]

Options:
  -Action init          Run project initialization (scriptable compatibility path).
  -TargetPath <path>   Target project directory.
  -ProjectName <name>  Project name. Defaults to the target directory name.
  -Owner <name>        MIT license owner.
  -Mode New|Existing   Initialization mode. Defaults to New.
  -Force               Refresh AWZ-managed files in Existing mode.
  -DryRunOnly          Stop after the mandatory preview.
  -Yes                  Apply after preview without an interactive confirmation.
  -Classic              Use the minimal line-oriented prompt flow.
  -RenderDemo           Print a deterministic visual frame for preview/testing.
  -Help, -h, --help    Show this help message.

PowerShell paths containing spaces:
  & 'E:\Project\AWZ Workflow\scripts\awz.ps1'
"@
}

function Read-RequiredValue {
    param(
        [string]$Prompt,
        [string]$Value
    )

    if ($Value) {
        return $Value
    }
    $result = Read-AwzTuiInput $Prompt
    if (-not $result) {
        throw "$Prompt cannot be empty."
    }
    return $result
}

function Normalize-Mode {
    param([string]$Value)

    if (-not $Value) {
        return "New"
    }
    switch ($Value.ToLowerInvariant()) {
        "new" { return "New" }
        "existing" { return "Existing" }
        default { throw "Mode must be New or Existing: $Value" }
    }
}

function New-InitParams {
    param(
        [string]$Target,
        [string]$Project,
        [string]$LicenseOwner,
        [string]$SelectedMode,
        [bool]$Refresh
    )

    $params = @{
        TargetPath = $Target
        ProjectName = $Project
        Owner = $LicenseOwner
        Mode = $SelectedMode
    }
    if ($Refresh) {
        $params.Force = $true
    }
    return $params
}

function Invoke-ScriptedFlow {
    param(
        [string]$InitializerPath,
        [bool]$UseClassicMenu
    )

    if ($UseClassicMenu -and (-not $script:Action)) {
        Write-Host "AWZ Workflow" -ForegroundColor Cyan
        Write-Host "安全初始化与项目接入"
        Write-Host ""
        Write-Host "  1. 创建新项目"
        Write-Host "  2. 接入已有项目"
        Write-Host "  Q. 退出"
        $rawChoice = Read-AwzTuiInput "请选择"
        if ($null -eq $rawChoice) {
            Write-Host "输入已关闭，安全退出。" -ForegroundColor Yellow
            return
        }
        $choice = $rawChoice.Trim().ToLowerInvariant()
        switch ($choice) {
            "1" { $script:Action = "init"; $script:Mode = "New" }
            "2" { $script:Action = "init"; $script:Mode = "Existing" }
            "q" { Write-Host "已退出。"; return }
            default { throw "Unknown menu choice: $choice" }
        }
    }

    if ($script:Action.ToLowerInvariant() -ne "init") {
        throw "Unsupported action: $($script:Action). Current TUI supports init only."
    }
    $script:Mode = Normalize-Mode $script:Mode
    $script:TargetPath = Read-RequiredValue -Prompt "目标目录" -Value $script:TargetPath
    if (-not $script:ProjectName) {
        $trimmedTarget = $script:TargetPath.TrimEnd([char[]]@('\', '/'))
        $script:ProjectName = Split-Path -Leaf $trimmedTarget
    }
    if (-not $script:ProjectName) {
        throw "Cannot infer ProjectName from target path: $($script:TargetPath)"
    }

    if ($UseClassicMenu -and $script:Mode -eq "Existing" -and (-not $script:Force)) {
        $rawRefreshChoice = Read-AwzTuiInput "是否刷新 AWZ 管理的本地指导文件？[y/N]"
        $refreshChoice = if ($null -eq $rawRefreshChoice) { "" } else { $rawRefreshChoice.Trim().ToLowerInvariant() }
        $script:Force = $refreshChoice -in @("y", "yes")
    }

    $params = New-InitParams -Target $script:TargetPath -Project $script:ProjectName -LicenseOwner $script:Owner -SelectedMode $script:Mode -Refresh ([bool]$script:Force)
    Write-Host ""
    Write-Host "== 变更预览 ==" -ForegroundColor Cyan
    Write-Host "目标：$($script:TargetPath)"
    Write-Host "项目：$($script:ProjectName)"
    Write-Host "模式：$($script:Mode)"
    Write-Host ""
    & $InitializerPath @params -DryRun

    if ($script:DryRunOnly) {
        Write-Host "DryRunOnly：未写入任何文件。" -ForegroundColor Green
        return
    }

    $confirmed = [bool]$script:Yes
    if (-not $confirmed) {
        if ($script:Mode -eq "Existing" -and $script:Force) {
            $confirmed = (Read-AwzTuiInput "输入 APPLY 继续") -ceq "APPLY"
        }
        else {
            $rawConfirmation = Read-AwzTuiInput "确认执行？[y/N]"
            $confirmed = $null -ne $rawConfirmation -and $rawConfirmation.Trim().ToLowerInvariant() -in @("y", "yes")
        }
    }
    if (-not $confirmed) {
        Write-Host "已取消，未执行写入。" -ForegroundColor Yellow
        return
    }

    & $InitializerPath @params
    Write-Host "项目已处理：$($script:TargetPath)" -ForegroundColor Green
    if (Test-Path -LiteralPath (Join-Path $script:TargetPath ".git")) {
        & git -C $script:TargetPath status --short
    }
}

function Invoke-InitializationWizard {
    param(
        [string]$InitializerPath,
        [string]$InitialMode = ""
    )

    $form = "init"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    $infoStep = "01  模式   ───   02 [信息]  ───   03  预览   ───   04  执行"
    $mainSteps = @(
        New-AwzFormStep "mode" {
            param($d)
            Select-AwzTuiOption -Title "选择工作模式" -Subtitle "新项目与已有项目采用完全不同的安全边界" -Step "01 [模式]  ───   02  信息   ───   03  预览   ───   04  执行" -Options @(
                [pscustomobject]@{ Label = "创建新项目"; Description = "仅允许不存在或完全为空的目标目录"; Value = "New" },
                [pscustomobject]@{ Label = "接入已有项目"; Description = "显式保留项目自有文件，只补充 AWZ 基线"; Value = "Existing" }
            ) -AllowBack -SelectedValue ([string]$d["mode"])
        }
        New-AwzFormStep "target" {
            param($d)
            Read-AwzTuiText -Title "项目位置" -Label "目标目录" -Value ([string]$d["target"]) -Hint "示例：E:\Project\My App" -Step $infoStep -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "project" {
            param($d)
            $projectDefault = if ($d.ContainsKey("project")) { [string]$d["project"] } else { Split-Path -Leaf ([string]$d["target"]).TrimEnd([char[]]@('\', '/')) }
            Read-AwzTuiText -Title "项目身份" -Label "项目名称" -Value $projectDefault -Hint "可直接按 Enter 使用目录名" -Step $infoStep -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "license" {
            param($d)
            $licenseDefault = if ($d.ContainsKey("license")) { [string]$d["license"] } else { $script:Owner }
            Read-AwzTuiText -Title "许可证信息" -Label "MIT License Owner" -Value $licenseDefault -Hint "只用于生成新项目 LICENSE" -Step $infoStep -Required -AllowBack -ExitOnQuit
        }
    )
    $refreshStep = New-AwzFormStep "refresh" {
        param($d)
        Select-AwzTuiOption -Title "已有项目策略" -Subtitle "项目自有根文件始终受保护" -Step $infoStep -Options @(
            [pscustomobject]@{ Label = "只补充缺失文件"; Description = "推荐；不会覆盖任何已存在文件"; Value = "Preserve" },
            [pscustomobject]@{ Label = "刷新 AWZ 指导文件"; Description = "仅更新 AGENTS、CLAUDE 与 agent-room 模板"; Value = "Refresh" }
        ) -AllowBack -SelectedValue ([string]$d["refresh"])
    }

    $applying = $false
    try {
        # A mode chosen on the home menu skips the mode page; back from the target still reaches it.
        if ($InitialMode -and -not $draft.ContainsKey("mode")) { $draft["mode"] = $InitialMode }
        $formStart = if ($draft.ContainsKey("mode")) { 1 } else { 0 }
        $stage = "form"
        while ($true) {
            if ($stage -eq "form") {
                $formResult = Invoke-AwzFormSteps -Draft $draft -Steps $mainSteps -StartIndex $formStart
                if ($formResult -ne "done") { return }
                $formStart = $mainSteps.Count - 1
                if ($draft["mode"] -eq "Existing") { $stage = "refresh" } else { $draft.Remove("refresh"); $stage = "review" }
            }
            if ($stage -eq "refresh") {
                $formResult = Invoke-AwzFormSteps -Draft $draft -Steps @($refreshStep)
                if ($formResult -eq "exit") { return }
                if ($formResult -eq "back") { $stage = "form"; continue }
                $stage = "review"
            }
            # Review, log and confirmation return to the field answered last: the strategy page for Existing, the license otherwise.
            $lastInputStage = if ($draft["mode"] -eq "Existing") { "refresh" } else { "form" }
            $selectedMode = $draft["mode"]
            $target = $draft["target"]
            $project = $draft["project"]
            $licenseOwner = $draft["license"]
            $refresh = $draft["refresh"] -eq "Refresh"

            $params = New-InitParams -Target $target -Project $project -LicenseOwner $licenseOwner -SelectedMode $selectedMode -Refresh $refresh
            Show-AwzTuiFrame -Title "正在生成变更计划" -Subtitle "只读检查，不会创建或修改文件" -Content @("", "                 ◇  ANALYZING TARGET", "", "                 检查目录、模板与 Git 前置条件…") -Step "01  模式   ───   02  信息   ───   03 [预览]  ───   04  执行" -Footer "请稍候"
            $preview = @(& $InitializerPath @params -DryRun *>&1 | ForEach-Object { $_.ToString() })
            $logResult = Show-AwzTuiLog -Title "DryRun 检查完成" -Subtitle "以下是初始化器的原始 DryRun 输出" -Lines $preview -Step "01  模式   ───   02  信息   ───   03 [预览]  ───   04  执行"
            if ($logResult -eq "__AWZ_EXIT__") { return }
            if ($logResult -eq "__AWZ_BACK__") { $stage = $lastInputStage; continue }
            $apply = Show-AwzTuiPreview -PreviewLines $preview -Target $target -Project $project -SelectedMode $selectedMode -Refresh $refresh
            if ($apply -eq "__AWZ_BACK__") { $stage = $lastInputStage; continue }
            if ($apply -ne "__AWZ_APPLY__") { return }

            if ($selectedMode -eq "Existing" -and $refresh) {
                $confirmation = Read-AwzTuiText -Title "高风险确认" -Label "输入 APPLY 继续刷新 AWZ 指导文件" -Hint "README、LICENSE、.gitignore 与 .env.example 仍不会被覆盖" -Step "01  模式   ───   02  信息   ───   03  预览   ───   04 [执行]" -Required -AllowBack -ExitOnQuit
                if ($confirmation -eq "__AWZ_BACK__") { $stage = $lastInputStage; continue }
                if ($confirmation -cne "APPLY") { return }
            }

            Show-AwzTuiFrame -Title "正在应用" -Subtitle "底层初始化器正在执行已预览的计划" -Content @("", "                 ◆  APPLYING BASELINE", "", "                 写入模板并验证 Git 状态…") -Step "01  模式   ───   02  信息   ───   03  预览   ───   04 [执行]" -Footer "请勿关闭终端"
            $applying = $true
            $applyOutput = @(& $InitializerPath @params *>&1 | ForEach-Object { $_.ToString() })
            $applying = $false
            $applyLogResult = Show-AwzTuiLog -Title "初始化已执行" -Subtitle "以下是初始化器的原始输出" -Lines $applyOutput -Step "01  模式   ───   02  信息   ───   03  预览   ───   04 [执行]"
            if ($applyLogResult -eq "__AWZ_EXIT__") { return }
            $gitStatus = @()
            if (Test-Path -LiteralPath (Join-Path $target ".git")) {
                $gitStatus = @(& git -C $target status --short 2>&1 | ForEach-Object { $_.ToString() })
            }
            $content = @(
                "✓ 操作完成",
                "",
                "目标   $target",
                "模式   $selectedMode",
                "写入日志   $($applyOutput.Count) 行",
                "Git 待提交   $($gitStatus.Count) 项",
                "",
                "下一步：进入项目目录并检查 git status"
            )
            Show-AwzTuiFrame -Title "项目已准备就绪" -Subtitle "AWZ Workflow baseline applied successfully" -Content $content -Step "01  模式   ───   02  信息   ───   03  预览   ───   04 [完成]" -Footer "按 Enter 返回终端"
            Read-Host "按 Enter 返回终端" | Out-Null
            return
        }
    }
    catch {
        $message = $_.Exception.Message
        if ($applying) {
            # A failure during apply may leave partial writes; never claim nothing changed.
            Show-AwzTuiFrame -Title "初始化结果未知" -Subtitle "执行阶段出错，可能已部分写入" -Content @("✕ $message", "", "目标   $target", "请先检查目标目录与 git status，再决定是否重新 DryRun。", "不要直接重试 apply。") -Step "01  模式   ───   02  信息   ───   03  预览   ───   04 [未知]" -Footer "按 Enter 返回终端"
            Read-Host "按 Enter 返回终端" | Out-Null
            return
        }
        Show-AwzTuiFrame -Title "操作未执行" -Subtitle "安全检查或初始化过程返回错误" -Content @("✕ $message", "", "没有通过预览的计划不会进入执行阶段。", "请检查目标路径或改用 Existing 模式。") -Step "01  模式   ───   02  信息   ───   03 [阻止]  ───   04  执行" -Footer "按 Enter 返回终端"
        Read-Host "按 Enter 返回终端" | Out-Null
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-AwzJsonCommand {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments,
        [int[]]$AcceptedExitCodes = @(0)
    )

    Invoke-AwzCoreCommand -ScriptPath $ScriptPath -Arguments $Arguments -AcceptedExitCodes $AcceptedExitCodes -SessionState $script:AwzSession
}

function Invoke-AwzRoute {
    param(
        [Parameter(Mandatory)] [string]$Route,
        [Parameter(Mandatory)] [scriptblock]$Page
    )

    $depth = $script:AwzSession.BackStack.Count
    Set-AwzSessionRoute -State $script:AwzSession -Route $Route -Push | Out-Null
    try {
        & $Page
    }
    finally {
        # Unwind to the caller's level even when the page throws or exits early.
        while ($script:AwzSession.BackStack.Count -gt $depth) {
            Pop-AwzSessionRoute -State $script:AwzSession | Out-Null
        }
    }
}

function Select-AwzRouteOption {
    param(
        [string]$Title,
        [string]$Subtitle,
        [string]$Step,
        [object[]]$Options,
        [switch]$Compact,
        [switch]$AllowBack
    )

    $route = $script:AwzSession.Route
    $previous = Get-AwzSessionSelection -State $script:AwzSession -Route $route
    $selected = Select-AwzTuiOption -Title $Title -Subtitle $Subtitle -Step $Step -Options $Options -Compact:$Compact -AllowBack:$AllowBack -SelectedValue $previous
    if ($selected -and $selected -ne "__AWZ_BACK__") {
        Set-AwzSessionSelection -State $script:AwzSession -Route $route -Value $selected
    }
    return $selected
}

function Invoke-AwzFormSteps {
    # Each step reads one field from the draft and returns a value, __AWZ_BACK__ or __AWZ_EXIT__.
    # Back moves exactly one step and keeps every entered value; back from the first step leaves the form.
    param(
        [Parameter(Mandatory)] [hashtable]$Draft,
        [Parameter(Mandatory)] [object[]]$Steps,
        [int]$StartIndex = 0
    )

    $index = [Math]::Min([Math]::Max(0, $StartIndex), $Steps.Count - 1)
    while ($index -lt $Steps.Count) {
        $step = $Steps[$index]
        $value = & $step.Read $Draft
        if ($null -eq $value -or $value -eq "__AWZ_EXIT__") { return "exit" }
        if ($value -eq "__AWZ_BACK__") {
            if ($index -eq 0) { return "back" }
            $index--
            continue
        }
        $Draft[$step.Name] = [string]$value
        $index++
    }
    return "done"
}

function New-AwzFormStep {
    param([string]$Name, [scriptblock]$Read)
    [pscustomobject]@{ Name = $Name; Read = $Read }
}

function Invoke-ReferencePlanApply {
    param(
        [string]$ReferenceCli,
        [string[]]$Arguments,
        [string]$Title,
        [string]$ConfirmToken = "A",
        [int[]]$AcceptedExitCodes = @(0)
    )

    $preview = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments (@($Arguments) + @("--dry-run")) -AcceptedExitCodes $AcceptedExitCodes
    $plan = $preview.plan
    if ($null -eq $plan -or $script:AwzSession.ActivePlan.Status -cne "ready") {
        throw "DryRun has no applicable plan. $(@($preview.blockedBy) -join '; ')"
    }
    $content = [System.Collections.Generic.List[string]]::new()
    $content.Add("Operation  $($preview.operation)")
    $content.Add("Plan       $($plan.planHash)")
    $content.Add("")
    foreach ($change in @($plan.changes)) {
        $content.Add("$($change.kind)  $($change.summary)")
        $content.Add("    $($change.target)")
    }
    foreach ($warning in @($preview.warnings)) { $content.Add("WARN  $warning") }
    foreach ($blocker in @($preview.blockedBy)) { $content.Add("BLOCK $blocker") }
    $content.Add("")
    $content.Add("输入 $ConfirmToken 应用；B 返回；Q 退出。")
    Show-AwzTuiFrame -Title "$Title · 预览" -Subtitle "DryRun 完成；apply 必须匹配当前 planHash" -Content $content.ToArray() -Step "HOME  ───  REFERENCE  ───  [WRITE PREVIEW]" -Footer "$ConfirmToken 应用；B 返回；Q 退出"
    while ($true) {
        $rawChoice = Read-AwzTuiInput "输入 $ConfirmToken 应用，B 返回或 Q 退出"
        if ($null -eq $rawChoice) { Set-AwzSessionPlanStale -State $script:AwzSession; return "__AWZ_EXIT__" }
        $choice = $rawChoice.Trim()
        if ($choice -match '^[bB]$') { Set-AwzSessionPlanStale -State $script:AwzSession; return "__AWZ_BACK__" }
        if ($choice -match '^[qQ]$') { Set-AwzSessionPlanStale -State $script:AwzSession; return "__AWZ_EXIT__" }
        $matches = if ($ConfirmToken -eq "A") { $choice -match '^[aA]$' } else { $choice -ceq $ConfirmToken }
        if (-not $matches) { continue }
        return Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments (@($Arguments) + @("--plan-hash", [string]$plan.planHash)) -AcceptedExitCodes $AcceptedExitCodes
    }
}

function Show-AwzReadOnlyPage {
    param(
        [string]$Title,
        [string]$Subtitle,
        [string[]]$Content,
        [string]$Step = "HOME [控制中心]"
    )

    $pageSize = 14
    $page = 0
    $pageCount = [Math]::Max(1, [Math]::Ceiling(@($Content).Count / $pageSize))
    while ($true) {
        $start = $page * $pageSize
        $pageLines = @($Content | Select-Object -Skip $start -First $pageSize)
        $pageTitle = if ($pageCount -gt 1) { "$Title [$($page + 1)/$pageCount]" } else { $Title }
        Show-AwzTuiFrame -Title $pageTitle -Subtitle $Subtitle -Content $pageLines -Step $Step -Footer "Enter/N 下一页；P 上一页；B 返回控制中心；Q 退出"
        $prompt = if ($page -lt ($pageCount - 1)) { "按 Enter/N 下一页，P 上一页，B 返回，Q 退出" } else { "按 Enter 继续，P 上一页，B 返回，Q 退出" }
        $rawChoice = Read-AwzTuiInput $prompt
        if ($null -eq $rawChoice) { return "exit" }
        $choice = $rawChoice.Trim()
        if ($choice -match '^[bB]$') { return "back" }
        if ($choice -match '^[qQ]$') { return "exit" }
        if ($choice -match '^[pP]$') { if ($page -gt 0) { $page-- }; continue }
        if ($page -lt ($pageCount - 1)) { $page++; continue }
        return "back"
    }
}

function Get-AwzTransactionOutcome {
    param([object]$Transaction)

    if ($null -eq $Transaction) { return "结果未知" }
    $state = [string]$Transaction.state
    $completed = [int]$Transaction.completed
    $remaining = [int]$Transaction.remaining
    if ($state -eq "completed" -and $remaining -eq 0) { return "完成" }
    if ($completed -gt 0 -and $remaining -gt 0) { return "部分完成" }
    if ($state -in @("planned", "failed") -and $completed -eq 0) { return "未执行" }
    return "结果未知"
}

function Invoke-ReferenceListBrowser {
    param([string]$ReferenceCli)

    try {
        while ($true) {
            $list = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("list")
            $references = @($list.data.references)
            if ($references.Count -eq 0) {
                return Show-AwzReadOnlyPage -Title "Reference Library" -Subtitle "机器级参考项目库" -Content @(
                    "Reference root   $($list.data.referenceRoot)",
                    "状态             尚未登记 reference",
                    "",
                    '请选择 Reference Center 中的“新增 reference”开始登记。'
                ) -Step "HOME  ───  [REFERENCE]  ───  DETAIL"
            }

            $options = @(
                foreach ($reference in $references) {
                    [pscustomobject]@{
                        Label = [string]$reference.id
                        Description = "$($reference.state.status)  ·  version $($reference.version)"
                        Value = [string]$reference.id
                    }
                }
            )
            $healthyCount = @($references | Where-Object { $_.state.status -eq "ok" }).Count
            $configSource = if ($list.data.configured) { "显式配置" } else { "默认路径" }
            $selected = Select-AwzTuiOption -Title "Reference Library" -Subtitle "$($references.Count) 个条目 · 正常 $healthyCount · $configSource · $($list.data.referenceRoot)" -Step "HOME  ───  [REFERENCE]  ───  DETAIL" -Options $options -AllowBack -SelectedValue $script:AwzSession.LibraryContext.SelectedId
            if (-not $selected) { return "exit" }
            if ($selected -eq "__AWZ_BACK__") { return "back" }
            $script:AwzSession.LibraryContext.SelectedId = $selected

            $detail = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("show", "--id", $selected)
            $reference = $detail.data.reference
            $state = $reference.state
            $issues = @($state.issues)
            $content = @(
                "ID        $($reference.id)",
                "状态      $($state.status)",
                "版本      $($reference.version)",
                "分支      $($state.branch)",
                "Revision  $($reference.revision)",
                "License   $($reference.license)",
                "Trust     $($reference.trust)",
                "Path      $($state.path)",
                "Remote    $($state.remote)",
                "Issues    $($issues.Count)"
            )
            foreach ($issue in ($issues | Select-Object -First 3)) {
                $content += "  ! $issue"
            }
            $pageResult = Show-AwzReadOnlyPage -Title "Reference 详情：$($reference.name)" -Subtitle "只读状态；不会 fetch、update 或修改 catalog" -Content $content -Step "HOME  ───  REFERENCE  ───  [DETAIL]"
            if ($pageResult -eq "exit") { return "exit" }
        }
    }
    catch {
        return Show-AwzReadOnlyPage -Title "Reference Library 不可用" -Subtitle "只读命令返回错误" -Content @(
            "✕ $($_.Exception.Message)",
            "",
            "没有执行任何 Reference Library 写操作。"
        ) -Step "HOME  ───  [REFERENCE ERROR]"
    }
}

function Invoke-ReferenceAdd {
    param([string]$ReferenceCli)

    $form = "reference.add"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    $steps = @(
        New-AwzFormStep "kind" {
            param($d)
            Select-AwzTuiOption -Title "新增 Reference" -Subtitle "先选择来源；整个流程都会先 DryRun" -Step "HOME  ───  REFERENCE  ───  [ADD SOURCE]" -Options @(
                [pscustomobject]@{ Label = "Public Git URL"; Description = "校验公开 HTTPS/SSH 仓库地址，确认后才 clone"; Value = "public" },
                [pscustomobject]@{ Label = "导入本地 clone"; Description = "显式允许本地 fixture/已有 Git 仓库，不访问网络"; Value = "local" }
            ) -AllowBack -SelectedValue ([string]$d["kind"])
        }
        New-AwzFormStep "source" {
            param($d)
            $sourceLabel = if ($d["kind"] -eq "public") { "Public Git URL" } else { "本地 clone 路径" }
            $sourceHint = if ($d["kind"] -eq "public") { "仅允许公开 HTTPS/SSH Git 地址；不会执行仓库代码" } else { "必须是独立 Git 仓库；只读探测，不会修改来源目录" }
            Read-AwzTuiText -Title "新增 Reference" -Label $sourceLabel -Value ([string]$d["source"]) -Hint $sourceHint -Step "HOME  ───  REFERENCE  ───  [ADD SOURCE]" -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "id" {
            param($d)
            Read-AwzTuiText -Title "新增 Reference" -Label "Reference id" -Value ([string]$d["id"]) -Hint "小写字母、数字与连字符；用于 catalog 文件名和项目 mapping" -Step "HOME  ───  REFERENCE  ───  [ADD METADATA]" -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "name" {
            param($d)
            $nameDefault = if ($d.ContainsKey("name")) { [string]$d["name"] } else { [string]$d["id"] }
            Read-AwzTuiText -Title "新增 Reference" -Label "显示名称" -Value $nameDefault -Hint "可直接按 Enter 使用 id" -Step "HOME  ───  REFERENCE  ───  [ADD METADATA]" -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "category" {
            param($d)
            $categoryDefault = if ($d.ContainsKey("category")) { [string]$d["category"] } else { "general" }
            Read-AwzTuiText -Title "新增 Reference" -Label "Category" -Value $categoryDefault -Hint "例如 frontend、ai-presentation；不能包含路径分隔符" -Step "HOME  ───  REFERENCE  ───  [ADD METADATA]" -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "depth" {
            param($d)
            $depthDefault = if ($d.ContainsKey("depth")) { [string]$d["depth"] } else { "1" }
            Read-AwzTuiText -Title "新增 Reference" -Label "Clone depth" -Value $depthDefault -Hint "Public Git 使用浅 clone；本地导入忽略该值" -Step "HOME  ───  REFERENCE  ───  [ADD METADATA]" -Required -AllowBack -ExitOnQuit
        }
    )

    try {
        $startIndex = 0
        while ($true) {
            $formResult = Invoke-AwzFormSteps -Draft $draft -Steps $steps -StartIndex $startIndex
            if ($formResult -ne "done") { return $formResult }
            # Every later return to the form re-opens its last field with the draft intact.
            $startIndex = $steps.Count - 1
            $depthNumber = 0
            if (-not [int]::TryParse($draft["depth"], [ref]$depthNumber) -or $depthNumber -lt 1) {
                $invalidDepth = $draft["depth"]
                $draft.Remove("depth")
                $page = Show-AwzReadOnlyPage -Title "新增 Reference 未执行" -Subtitle "clone depth 必须是大于等于 1 的整数" -Content @("输入值：$invalidDepth", "", "没有 clone、写入 catalog 或创建目录。", "返回后重新输入 clone depth，其余字段保留。") -Step "HOME  ───  [ADD BLOCKED]"
                if ($page -eq "exit") { return "exit" }
                continue
            }

            $arguments = @("add", "--id", $draft["id"], "--name", $draft["name"], "--url", $draft["source"], "--category", $draft["category"], "--depth", [string]$depthNumber)
            if ($draft["kind"] -eq "local") { $arguments += "--allow-local" }
            $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments $arguments -Title "新增 $($draft["id"])"
            if ($applied -eq "__AWZ_EXIT__") { return "exit" }
            if ($applied -ne "__AWZ_BACK__") { break }
        }
        $transaction = $applied.data.transaction
        $content = @(
            "Operation    $($applied.operation)",
            "Reference    $($applied.data.id)",
            "Destination  $($applied.data.destination)",
            "Revision     $($applied.data.revision)",
            "Plan         $($applied.plan.planHash)",
            "Transaction  $($transaction.path)",
            "状态         $($transaction.state)",
            "结果         $(Get-AwzTransactionOutcome $transaction)",
            "",
            "仓库只被 clone/登记；未执行 submodule、hook、install 或 build。"
        )
        return Show-AwzReadOnlyPage -Title "Reference 已新增" -Subtitle "clone 与 catalog 登记完成" -Content $content -Step "HOME  ───  REFERENCE  ───  [ADD DONE]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "新增 Reference 未完成" -Subtitle "预览或 apply 被安全检查阻止" -Content @(
            "✕ $($_.Exception.Message)",
            "",
            "如果 clone 已完成但 catalog 失败，仓库会保留在 transaction 提示的 destination。",
            "请先查看 transaction/recovery，再重新运行 DryRun；不会自动删除保留仓库。"
        ) -Step "HOME  ───  [ADD ERROR]"
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-ReferenceCheckUpdate {
    param([string]$ReferenceCli)

    $referenceId = Read-AwzTuiText -Title "检查 Reference 更新" -Label "Reference id" -Hint "会联网访问 origin，并把远端提交取到检查专用 ref；不改工作树、catalog 或当前分支" -Step "HOME  ───  REFERENCE  ───  [CHECK UPDATE]" -Required -AllowBack -ExitOnQuit
    if ($referenceId -eq "__AWZ_EXIT__") { return "exit" }
    if ($referenceId -eq "__AWZ_BACK__") { return "back" }
    try {
        $result = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("check-update", "--id", $referenceId, "--remote") -AcceptedExitCodes @(0, 1)
        $data = $result.data
        $content = [System.Collections.Generic.List[string]]::new()
        $content.Add("Reference    $($data.id)")
        $content.Add("Status       $($data.status)")
        $content.Add("Branch       $($data.branch)")
        $content.Add("Worktree     $(if ($data.dirty) { 'dirty' } else { 'clean' })")
        $content.Add("Local HEAD   $($data.head)")
        $content.Add("Remote HEAD  $($data.remoteHead)")
        if ($null -ne $data.behind) { $content.Add("Commits      behind $($data.behind) · ahead $($data.ahead)") }
        $content.Add("")
        foreach ($warning in @($result.warnings)) { $content.Add("WARN  $warning") }
        foreach ($blocker in @($result.blockedBy)) { $content.Add("BLOCK $blocker") }
        $subtitle = if ($result.exitCode -eq 0) { "已联网检查 origin；工作树、catalog 与当前分支未改，本页不会 apply" } else { "发现更新风险；工作树、catalog 与当前分支未改" }
        return Show-AwzReadOnlyPage -Title "Reference 更新检查" -Subtitle $subtitle -Content $content.ToArray() -Step "HOME  ───  REFERENCE  ───  [CHECK UPDATE]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "Reference 更新检查失败" -Subtitle "工作树、catalog 与当前分支未改" -Content @("✕ $($_.Exception.Message)", "", "请确认 remote 可访问后重试；本页不会执行 update。") -Step "HOME  ───  [CHECK UPDATE ERROR]"
    }
}

function Invoke-ReferenceUpdate {
    param([string]$ReferenceCli)

    $form = "reference.update"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    $idStep = New-AwzFormStep "id" {
        param($d)
        Read-AwzTuiText -Title "更新 Reference" -Label "Reference id" -Value ([string]$d["id"]) -Hint "只允许 fast-forward；dirty、detached 或 diverged 仓库会被阻止" -Step "HOME  ───  REFERENCE  ───  [UPDATE]" -Required -AllowBack -ExitOnQuit
    }
    try {
        # Preview B re-opens the id with its value; back from the id returns to the reference center.
        $applied = "__AWZ_BACK__"
        while ($applied -eq "__AWZ_BACK__") {
            $formResult = Invoke-AwzFormSteps -Draft $draft -Steps @($idStep)
            if ($formResult -ne "done") { return $formResult }
            $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments @("update", "--id", $draft["id"]) -Title "更新 $($draft["id"])"
        }
        if ($applied -eq "__AWZ_EXIT__") { return "exit" }
        $transaction = $applied.data.transaction
        return Show-AwzReadOnlyPage -Title "Reference 已更新" -Subtitle "fast-forward 与 catalog 刷新完成" -Content @(
            "Reference    $($applied.data.id)",
            "Local HEAD   $($applied.data.head)",
            "Remote HEAD  $($applied.data.remoteHead)",
            "Transaction  $($transaction.path)",
            "状态         $($transaction.state)",
            "",
            "未执行 reset、stash 或强制覆盖。"
        ) -Step "HOME  ───  REFERENCE  ───  [UPDATE DONE]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "Reference 更新结果未知" -Subtitle "无法确认 apply 是否完成" -Content @("✕ $($_.Exception.Message)", "", "请先查看 transaction/recovery，再决定是否重新 DryRun。", "不会自动 reset、stash、覆盖或删除保留仓库。") -Step "HOME  ───  [UPDATE UNKNOWN]"
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-ReferenceRemoval {
    param([string]$ReferenceCli)

    $form = "reference.removal"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    # One identifier per action, so a trash id is never prefilled into unregister and vice versa.
    $identifierStep = New-AwzFormStep "identifier" {
        param($d)
        $action = $d["action"]
        $label = if ($action -eq "restore") { "Trash id" } else { "Reference id" }
        $hint = if ($action -eq "restore") { "输入 trash 目录名；可从 trash 完成页复制" } else { "必须已登记；映射占用时核心层会明确阻止" }
        Read-AwzTuiText -Title "Reference 登记生命周期" -Label $label -Value ([string]$d["identifier.$action"]) -Hint $hint -Step "HOME  ───  REFERENCE  ───  [REMOVAL]" -Required -AllowBack -ExitOnQuit
    }
    try {
        while ($true) {
            $selected = Select-AwzRouteOption -Title "Reference 登记生命周期" -Subtitle "删除默认进入可恢复 trash；先检查项目映射" -Step "HOME  ───  REFERENCE  ───  [REMOVAL]" -Options @(
                [pscustomobject]@{ Label = "取消登记"; Description = "移除 catalog，保留全局 clone；映射占用时阻止"; Value = "unregister" },
                [pscustomobject]@{ Label = "移入 trash"; Description = "repo 与 catalog 一起移入 root/trash，可恢复"; Value = "trash" },
                [pscustomobject]@{ Label = "从 trash 恢复"; Description = "按 manifest 恢复；目标已存在时拒绝覆盖"; Value = "restore" }
            ) -AllowBack
            if (-not $selected) { return "exit" }
            if ($selected -eq "__AWZ_BACK__") { return "back" }
            $draft["action"] = $selected
            $token = if ($selected -eq "trash") { "TRASH" } elseif ($selected -eq "restore") { "RESTORE" } else { "UNREGISTER" }
            try {
                # Preview B returns to the identifier with its value; back from the identifier returns to the menu.
                $applied = "__AWZ_BACK__"
                while ($applied -eq "__AWZ_BACK__") {
                    $formResult = Invoke-AwzFormSteps -Draft $draft -Steps @($identifierStep)
                    if ($formResult -eq "exit") { return "exit" }
                    if ($formResult -eq "back") { break }
                    $identifier = $draft["identifier"]
                    $draft["identifier.$selected"] = $identifier
                    $arguments = if ($selected -eq "restore") { @("restore", "--trash-id", $identifier) } else { @($selected, "--id", $identifier) }
                    $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments $arguments -Title "$token $identifier" -ConfirmToken $token
                }
                if ($applied -eq "__AWZ_EXIT__") { return "exit" }
                if ($applied -eq "__AWZ_BACK__") { continue }
                $draft.Remove("identifier.$selected")
                $transaction = $applied.data.transaction
                $target = if ($selected -eq "trash") { $applied.data.trash } elseif ($selected -eq "restore") { $applied.data.repository } else { $applied.data.repository }
                $page = Show-AwzReadOnlyPage -Title "Reference $token 已完成" -Subtitle "操作已按预览计划执行" -Content @(
                    "Reference    $($applied.data.id)",
                    "Target       $target",
                    "Transaction  $($transaction.path)",
                    "状态         $($transaction.state)",
                    "",
                    $(if ($selected -eq "trash") { "可使用 trash id 进入 restore；不要直接删除 trash。" } elseif ($selected -eq "restore") { "恢复 manifest 已归档到 logs/restores。" } else { "全局 clone 已保留，可用同一 id 重新登记。" })
                ) -Step "HOME  ───  REFERENCE  ───  [REMOVAL DONE]"
                if ($page -eq "exit") { return "exit" }
            }
            catch {
                $page = Show-AwzReadOnlyPage -Title "Reference $token 未完成" -Subtitle "操作被安全检查阻止" -Content @("✕ $($_.Exception.Message)", "", "请先处理映射占用或路径冲突，再重新 DryRun。") -Step "HOME  ───  [REMOVAL ERROR]"
                if ($page -eq "exit") { return "exit" }
            }
        }
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-ReferenceMapping {
    param([string]$ReferenceCli)

    $project = Read-AwzTuiText -Title "项目 Reference mapping" -Label "项目目录" -Hint "读取 .awz/references.json；本页只读，不会修改 mapping 或 context" -Step "HOME  ───  REFERENCE  ───  [PROJECT MAPPING]" -Required -AllowBack -ExitOnQuit
    if ($project -eq "__AWZ_BACK__") { return "back" }
    if ($project -eq "__AWZ_EXIT__") { return "exit" }
    try {
        $result = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("status", "--project", $project) -AcceptedExitCodes @(0, 1)
        $data = $result.data
        $entries = @($data.projectMappingEntries)
        $content = [System.Collections.Generic.List[string]]::new()
        $content.Add("项目      $project")
        $content.Add("映射      $($entries.Count) · unresolved $(@($data.unresolved).Count)")
        $content.Add("")
        if ($entries.Count -eq 0) {
            $content.Add("当前项目没有映射 Reference。")
        }
        foreach ($entry in $entries) {
            $required = if ($entry.required) { "required" } else { "optional" }
            $content.Add("$($entry.status.ToUpper())  $($entry.id)  [$required]")
            if ($entry.purpose) { $content.Add("    用途：$($entry.purpose)") }
            if ($entry.path) { $content.Add("    路径：$($entry.path)") }
            foreach ($issue in (@($entry.issues) | Select-Object -First 1)) {
                $content.Add("    ! $issue")
            }
        }
        $subtitle = if (@($data.unresolved).Count -gt 0) { "发现 unresolved mapping；本页不会自动修复" } else { "只读项目映射状态" }
        return Show-AwzReadOnlyPage -Title "项目 Reference mapping" -Subtitle $subtitle -Content $content.ToArray() -Step "HOME  ───  REFERENCE  ───  [PROJECT MAPPING]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "项目 mapping 不可用" -Subtitle "只读命令返回错误" -Content @(
            "✕ $($_.Exception.Message)",
            "",
            "没有执行任何 mapping 或 context 写操作。"
        ) -Step "HOME  ───  [MAPPING ERROR]"
    }
}

function Invoke-ReferenceConfigure {
    param([string]$ReferenceCli)

    $form = "reference.configure"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    $steps = @(
        New-AwzFormStep "root" {
            param($d)
            Read-AwzTuiText -Title "配置 Reference root" -Label "Reference root" -Value ([string]$d["root"]) -Hint "机器级目录；不会 clone 或更新仓库" -Step "HOME  ───  REFERENCE  ───  [CONFIGURE]" -Required -AllowBack -ExitOnQuit
        }
        New-AwzFormStep "depth" {
            param($d)
            $depthDefault = if ($d.ContainsKey("depth")) { [string]$d["depth"] } else { "1" }
            Read-AwzTuiText -Title "配置 Clone depth" -Label "默认 clone depth" -Value $depthDefault -Hint "输入大于等于 1 的整数" -Step "HOME  ───  REFERENCE  ───  [CONFIGURE]" -Required -AllowBack -ExitOnQuit
        }
    )
    try {
        $startIndex = 0
        while ($true) {
            $formResult = Invoke-AwzFormSteps -Draft $draft -Steps $steps -StartIndex $startIndex
            if ($formResult -ne "done") { return $formResult }
            $startIndex = $steps.Count - 1
            $root = $draft["root"]
            $depthNumber = 0
            if (-not [int]::TryParse($draft["depth"], [ref]$depthNumber) -or $depthNumber -lt 1) {
                $invalidDepth = $draft["depth"]
                $draft.Remove("depth")
                $page = Show-AwzReadOnlyPage -Title "配置未执行" -Subtitle "clone depth 必须是大于等于 1 的整数" -Content @("输入值：$invalidDepth", "", "没有写入配置或创建 Reference root。", "返回后重新输入 clone depth，Reference root 保留。") -Step "HOME  ───  [CONFIGURE BLOCKED]"
                if ($page -eq "exit") { return "exit" }
                continue
            }
            $decision = Invoke-ReferenceConfigurePreview -ReferenceCli $ReferenceCli -Root $root -Depth $depthNumber
            if ($decision -eq "back") { continue }
            if ($decision -eq "exit") { return "exit" }
            return "back"
        }
    }
    catch {
        return Show-AwzReadOnlyPage -Title "配置 Reference root 失败" -Subtitle "没有执行未预览的写入" -Content @("✕ $($_.Exception.Message)", "", "可重新运行 DryRun 后再试。") -Step "HOME  ───  [CONFIGURE ERROR]"
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-ReferenceConfigurePreview {
    # Returns "back" to re-open the form, "exit", or "done" after the receipt is dismissed.
    param([string]$ReferenceCli, [string]$Root, [int]$Depth)

    $preview = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("configure", "--root", $Root, "--depth", [string]$Depth, "--dry-run")
    $plan = $preview.plan
    if ($null -eq $plan -or $script:AwzSession.ActivePlan.Status -cne "ready") { throw "Configure DryRun has no applicable plan." }
    $content = @(
        "Root      $Root",
        "Depth     $Depth",
        "Plan      $($plan.planHash)",
        "",
        "以下变更来自 configure DryRun："
    )
    foreach ($change in @($plan.changes)) {
        $content += "  $($change.kind)  $($change.summary)"
    }
    $content += ""
    $content += "输入 A 应用；B 返回；Q 退出。"
    Show-AwzTuiFrame -Title "配置 Reference root · 预览" -Subtitle "执行前确认结构化计划" -Content $content -Step "HOME  ───  REFERENCE  ───  [CONFIGURE PREVIEW]" -Footer "A 应用；B 返回；H 帮助；Q 退出"
    while ($true) {
        $rawChoice = Read-AwzTuiInput "输入 A 应用，B 返回，H 帮助或 Q 退出"
        if ($null -eq $rawChoice) { Set-AwzSessionPlanStale -State $script:AwzSession; return "exit" }
        $choice = $rawChoice.Trim()
        if ($choice -match '^[bB]$') { Set-AwzSessionPlanStale -State $script:AwzSession; return "back" }
        if ($choice -match '^[qQ]$') { Set-AwzSessionPlanStale -State $script:AwzSession; return "exit" }
        if ($choice -match '^[hH?]$') {
            Show-AwzTuiFrame -Title "配置 Reference root · 帮助" -Subtitle "本页先 DryRun，再按 planHash 应用" -Content @("A  应用当前 planHash 对应的配置计划", "B  返回输入", "Q  退出控制中心") -Step "HOME  ───  REFERENCE  ───  [CONFIGURE HELP]" -Footer "按 Enter 返回预览"
            Read-Host "按 Enter 返回预览" | Out-Null
            continue
        }
        if ($choice -notmatch '^[aA]$') { continue }
        $applied = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("configure", "--root", $Root, "--depth", [string]$Depth, "--plan-hash", [string]$plan.planHash) -AcceptedExitCodes @(0)
        $transaction = $applied.data.transaction
        $page = Show-AwzReadOnlyPage -Title "Reference root 已配置" -Subtitle "配置写入完成；仓库仍未 clone 或更新" -Content @(
            "Root         $Root",
            "Config       $($applied.data.config.referenceRoot)",
            "Transaction  $($transaction.path)",
            "状态         $($transaction.state)"
        ) -Step "HOME  ───  REFERENCE  ───  [CONFIGURE DONE]"
        # The receipt's back leaves the completed form; it must not re-open the applied input.
        if ($page -eq "exit") { return "exit" }
        return "done"
    }
}

function Invoke-ReferenceProjectActions {
    param([string]$ReferenceCli)

    $form = "reference.project"
    $draft = Get-AwzSessionFormDraft -State $script:AwzSession -Form $form
    # The project directory is shared across actions; per-action fields are keyed by action
    # so an id typed for map is never prefilled into unmap.
    $projectStep = New-AwzFormStep "project" {
        param($d)
        Read-AwzTuiText -Title "项目 Reference lifecycle" -Label "项目目录" -Value ([string]$d["project"]) -Hint "项目必须存在" -Step "HOME  ───  REFERENCE  ───  [PROJECT ACTIONS]" -Required -AllowBack -ExitOnQuit
    }
    $mapIdStep = New-AwzFormStep "map.id" {
        param($d)
        Read-AwzTuiText -Title "Map reference" -Label "Reference id" -Value ([string]$d["map.id"]) -Hint "必须已登记到全局 catalog" -Step "HOME  ───  REFERENCE  ───  [MAP]" -Required -AllowBack -ExitOnQuit
    }
    $mapPurposeStep = New-AwzFormStep "map.purpose" {
        param($d)
        Read-AwzTuiText -Title "Map reference" -Label "Purpose" -Value ([string]$d["map.purpose"]) -Hint "可留空；说明本项目何时参考它" -Step "HOME  ───  REFERENCE  ───  [MAP]" -AllowBack -ExitOnQuit
    }
    $mapRequiredStep = New-AwzFormStep "map.required" {
        param($d)
        Select-AwzTuiOption -Title "Map reference" -Subtitle "required mapping 不可用时会阻止完整 context" -Step "HOME  ───  REFERENCE  ───  [MAP]" -Options @(
            [pscustomobject]@{ Label = "Optional"; Description = "参考不可用时继续工作"; Value = "optional" },
            [pscustomobject]@{ Label = "Required"; Description = "参考不可用时报告阻塞"; Value = "required" }
        ) -AllowBack -SelectedValue ([string]$d["map.required"])
    }
    $unmapIdStep = New-AwzFormStep "unmap.id" {
        param($d)
        Read-AwzTuiText -Title "Unmap reference" -Label "Reference id" -Value ([string]$d["unmap.id"]) -Hint "仅移除项目 mapping；不会删除全局 clone" -Step "HOME  ───  REFERENCE  ───  [UNMAP]" -Required -AllowBack -ExitOnQuit
    }
    $contextOutputStep = New-AwzFormStep "context.output" {
        param($d)
        Read-AwzTuiText -Title "Generate reference context" -Label "输出路径" -Value ([string]$d["context.output"]) -Hint "留空使用 docs/references/reference-context.md；路径必须位于项目内" -Step "HOME  ───  REFERENCE  ───  [CONTEXT]" -AllowBack -ExitOnQuit
    }

    try {
        while ($true) {
            $selected = Select-AwzRouteOption -Title "项目 Reference lifecycle" -Subtitle "所有写入都先 DryRun，再绑定 planHash apply" -Step "HOME  ───  REFERENCE  ───  [PROJECT ACTIONS]" -Options @(
                [pscustomobject]@{ Label = "Map reference"; Description = "新增或更新项目映射；不会修改全局 clone"; Value = "map" },
                [pscustomobject]@{ Label = "Unmap reference"; Description = "仅移除项目映射；全局 clone 保留"; Value = "unmap" },
                [pscustomobject]@{ Label = "Generate context"; Description = "生成项目本地 reference-context.md"; Value = "context" }
            ) -AllowBack
            if (-not $selected) { return "exit" }
            if ($selected -eq "__AWZ_BACK__") { return "back" }

            $steps = if ($selected -eq "map") { @($projectStep, $mapIdStep, $mapPurposeStep, $mapRequiredStep) } elseif ($selected -eq "unmap") { @($projectStep, $unmapIdStep) } else { @($projectStep, $contextOutputStep) }
            try {
                # Preview B re-opens the last field with every value kept; back from the project returns to the menu.
                $applied = "__AWZ_BACK__"
                $startIndex = 0
                while ($applied -eq "__AWZ_BACK__") {
                    $formResult = Invoke-AwzFormSteps -Draft $draft -Steps $steps -StartIndex $startIndex
                    if ($formResult -eq "exit") { return "exit" }
                    if ($formResult -eq "back") { break }
                    $startIndex = $steps.Count - 1
                    $project = $draft["project"]
                    if ($selected -eq "map") {
                        $arguments = @("map", "--project", $project, "--id", $draft["map.id"], "--purpose", $draft["map.purpose"])
                        if ($draft["map.required"] -eq "required") { $arguments += "--required" }
                        $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments $arguments -Title "Map $($draft["map.id"])"
                    }
                    elseif ($selected -eq "unmap") {
                        $arguments = @("unmap", "--project", $project, "--id", $draft["unmap.id"])
                        $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments $arguments -Title "Unmap $($draft["unmap.id"])" -ConfirmToken "UNMAP"
                    }
                    else {
                        $arguments = @("context", "--project", $project)
                        if ($draft["context.output"]) { $arguments += @("--output", $draft["context.output"]) }
                        $applied = Invoke-ReferencePlanApply -ReferenceCli $ReferenceCli -Arguments $arguments -Title "Generate reference context" -AcceptedExitCodes @(0, 1)
                    }
                }
                if ($applied -eq "__AWZ_EXIT__") { return "exit" }
                if ($applied -eq "__AWZ_BACK__") { continue }
                # Keep the project for the next action; the completed action's own fields start fresh.
                foreach ($key in @($draft.Keys | Where-Object { $_ -like "$selected.*" })) { $draft.Remove($key) }
                $transaction = $applied.data.transaction
                $outcome = Get-AwzTransactionOutcome $transaction
                $pageResult = Show-AwzReadOnlyPage -Title "Reference 写入结果" -Subtitle "$($applied.operation) · $outcome" -Content @(
                    "Operation    $($applied.operation)",
                    "Plan         $($applied.plan.planHash)",
                    "Transaction  $($transaction.path)",
                    "状态         $($transaction.state)",
                    "结果         $outcome",
                    "Completed    $($transaction.completed)",
                    "Remaining    $($transaction.remaining)"
                ) -Step "HOME  ───  REFERENCE  ───  [WRITE DONE]"
                if ($pageResult -eq "exit") { return "exit" }
            }
            catch {
                $pageResult = Show-AwzReadOnlyPage -Title "Reference 写入结果未知" -Subtitle "无法确认 apply 是否完成" -Content @("✕ $($_.Exception.Message)", "", "请先查看 transaction/recovery，再决定是否重新 DryRun。", "不要复用旧 planHash，也不要自动删除或覆盖保留内容。") -Step "HOME  ───  [WRITE UNKNOWN]"
                if ($pageResult -eq "exit") { return "exit" }
            }
        }
    }
    finally {
        Clear-AwzSessionFormDraft -State $script:AwzSession -Form $form
    }
}

function Invoke-ReferenceBrowser {
    param([string]$ReferenceCli)

    while ($true) {
        $selected = Select-AwzRouteOption -Title "Reference Library" -Subtitle "全局浏览、项目 mapping 与受控写入" -Step "HOME  ───  [REFERENCE CENTER]" -Options @(
            [pscustomobject]@{ Label = "浏览全局条目"; Description = "查看 reference 列表、详情与本地仓库状态"; Value = "list" },
            [pscustomobject]@{ Label = "新增 reference"; Description = "Public Git 或本地 clone；DryRun 后按 planHash 登记"; Value = "add" },
            [pscustomobject]@{ Label = "查看项目 mapping"; Description = "查看项目映射、用途、required 与 unresolved 状态"; Value = "mapping" },
            [pscustomobject]@{ Label = "配置 Reference root"; Description = "DryRun 预览后按 planHash 写入机器级配置"; Value = "configure" },
            [pscustomobject]@{ Label = "项目 mapping lifecycle"; Description = "map、unmap 与 context 的受控写入"; Value = "project-actions" },
            [pscustomobject]@{ Label = "检查 Reference 更新"; Description = "联网检查 origin，只更新检查专用 ref；dirty/diverged 明确阻止 update"; Value = "check-update" },
            [pscustomobject]@{ Label = "应用 Reference 更新"; Description = "DryRun 后仅允许 fast-forward，并记录 transaction"; Value = "update" },
            [pscustomobject]@{ Label = "登记生命周期"; Description = "取消登记、移入 trash 或恢复；映射占用/冲突时阻止"; Value = "removal" }
        ) -AllowBack
        if (-not $selected) { return "exit" }
        if ($selected -eq "__AWZ_BACK__") { return "back" }
        $handler = switch ($selected) {
            "list" { "Invoke-ReferenceListBrowser" }
            "add" { "Invoke-ReferenceAdd" }
            "mapping" { "Invoke-ReferenceMapping" }
            "configure" { "Invoke-ReferenceConfigure" }
            "project-actions" { "Invoke-ReferenceProjectActions" }
            "check-update" { "Invoke-ReferenceCheckUpdate" }
            "update" { "Invoke-ReferenceUpdate" }
            "removal" { "Invoke-ReferenceRemoval" }
        }
        if (-not $handler) { continue }
        $result = Invoke-AwzRoute -Route "REFERENCE/$($selected.ToUpperInvariant())" -Page { & $handler -ReferenceCli $ReferenceCli }
        if ($result -eq "exit") { return "exit" }
    }
}

function Invoke-ReferenceDoctor {
    param([string]$ReferenceCli)

    try {
        $doctor = Invoke-AwzJsonCommand -ScriptPath $ReferenceCli -Arguments @("doctor") -AcceptedExitCodes @(0, 1)
        $references = @($doctor.data.references)
        $problemReferences = @($references | Where-Object { $_.status -ne "ok" })
        $content = [System.Collections.Generic.List[string]]::new()
        $content.Add("配置      $($doctor.data.configured)")
        $content.Add("Root      $($doctor.data.referenceRoot)")
        $content.Add("Root 存在 $($doctor.data.rootExists)")
        $content.Add("Reference $($references.Count) · 问题 $($problemReferences.Count)")
        $content.Add("")
        foreach ($reference in ($references | Select-Object -First 3)) {
            $marker = if ($reference.status -eq "ok") { "✓" } else { "!" }
            $content.Add("$marker $($reference.id)  $($reference.status)")
            foreach ($issue in (@($reference.issues) | Select-Object -First 1)) {
                $content.Add("    $issue")
            }
        }
        foreach ($warning in (@($doctor.warnings) | Select-Object -First 1)) {
            $content.Add("WARN  $warning")
        }
        foreach ($blocker in (@($doctor.blockedBy) | Select-Object -First 1)) {
            $content.Add("BLOCK $blocker")
        }
        if ($problemReferences.Count -gt 0) {
            $content.Add("建议：检查上方问题后重新运行 Doctor；本页不会自动修复。")
        }
        $subtitle = if ($doctor.exitCode -eq 0) { "离线检查通过" } else { "发现需要处理的问题；本页不会自动修复" }
        return Show-AwzReadOnlyPage -Title "AWZ Doctor" -Subtitle $subtitle -Content $content.ToArray() -Step "HOME  ───  [DOCTOR]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "AWZ Doctor 不可用" -Subtitle "诊断命令返回错误" -Content @("✕ $($_.Exception.Message)") -Step "HOME  ───  [DOCTOR ERROR]"
    }
}

function Invoke-RefreshCheck {
    param([string]$RefreshCli)

    $target = Read-AwzTuiText -Title "安全刷新检查" -Label "项目目录" -Hint "只运行 DryRun，不会修改项目" -Step "HOME  ───  [REFRESH CHECK]" -Required -AllowBack -ExitOnQuit
    if ($target -eq "__AWZ_BACK__") { return "back" }
    if ($target -eq "__AWZ_EXIT__") { return "exit" }
    try {
        $refresh = Invoke-AwzJsonCommand -ScriptPath $RefreshCli -Arguments @("--target", $target, "--dry-run") -AcceptedExitCodes @(0, 2)
        $files = @($refresh.data.files)
        $updates = @($files | Where-Object { $_.classification -in @("create", "update") })
        $adopted = @($files | Where-Object { $_.classification -eq "adopt" })
        $conflicts = @($files | Where-Object { $_.classification -eq "conflict" })
        $content = [System.Collections.Generic.List[string]]::new()
        $content.Add("目标      $target")
        $content.Add("待更新    $($updates.Count)")
        $content.Add("首次接管  $($adopted.Count)")
        $content.Add("冲突      $($conflicts.Count)")
        $content.Add("Plan      $($refresh.plan.planHash)")
        $content.Add("")
        foreach ($item in ($files | Where-Object { $_.classification -ne "unchanged" } | Select-Object -First 5)) {
            $content.Add("$($item.classification.ToUpper())  $($item.path)")
        }
        $subtitle = if ($conflicts.Count -gt 0) { "发现本地冲突；refresh 已整体阻止" } else { "DryRun 完成；本页不会 apply" }
        return Show-AwzReadOnlyPage -Title "安全刷新检查" -Subtitle $subtitle -Content $content.ToArray() -Step "HOME  ───  [REFRESH CHECK]"
    }
    catch {
        return Show-AwzReadOnlyPage -Title "安全刷新检查失败" -Subtitle "没有修改目标项目" -Content @("✕ $($_.Exception.Message)") -Step "HOME  ───  [REFRESH ERROR]"
    }
}

function Invoke-TerminalWizard {
    param(
        [string]$InitializerPath,
        [string]$ReferenceCli,
        [string]$RefreshCli
    )

    while ($true) {
        $selected = Select-AwzRouteOption -Title "AWZ 控制中心" -Subtitle "项目初始化、参考库、刷新检查与离线诊断" -Step "HOME [控制中心]" -Compact -Options @(
            [pscustomobject]@{ Label = "创建新项目"; Description = "安全初始化空目录"; Value = "New" },
            [pscustomobject]@{ Label = "接入已有项目"; Description = "保留项目自有文件"; Value = "Existing" },
            [pscustomobject]@{ Label = "Reference Library"; Description = "浏览参考条目与本地状态"; Value = "Reference" },
            [pscustomobject]@{ Label = "安全刷新检查"; Description = "manifest DryRun，不执行写入"; Value = "Refresh" },
            [pscustomobject]@{ Label = "Doctor"; Description = "离线诊断配置与 reference"; Value = "Doctor" }
        )
        if (-not $selected) { return }
        if ($selected -in @("New", "Existing")) {
            # The wizard renders its own frames and returns nothing; leave its output stream untouched.
            Invoke-AwzRoute -Route "INIT" -Page { Invoke-InitializationWizard -InitializerPath $InitializerPath -InitialMode $selected }
            continue
        }
        $result = switch ($selected) {
            "Reference" { Invoke-AwzRoute -Route "REFERENCE" -Page { Invoke-ReferenceBrowser -ReferenceCli $ReferenceCli } }
            "Refresh" { Invoke-AwzRoute -Route "REFRESH" -Page { Invoke-RefreshCheck -RefreshCli $RefreshCli } }
            "Doctor" { Invoke-AwzRoute -Route "DOCTOR" -Page { Invoke-ReferenceDoctor -ReferenceCli $ReferenceCli } }
        }
        if ($result -eq "exit") { return }
    }
}

if ($Help -or $Action -in @("--help", "-h", "help")) {
    Show-Usage
    return
}

if ($RenderDemo) {
    New-AwzTuiFrame -Title "AWZ 控制中心" -Subtitle "项目初始化、参考库、刷新检查与离线诊断" -Content @(
        "[1]  创建新项目  ·  安全初始化空目录",
        "[2]  接入已有项目  ·  保留项目自有文件",
        "[3]  Reference Library  ·  浏览参考条目与本地状态",
        "[4]  安全刷新检查  ·  manifest DryRun，不执行写入",
        "[5]  Doctor  ·  离线诊断配置与 reference"
    ) -Step "HOME [控制中心]" -Footer "在面板下方输入编号；Q 退出" -Width 92
    return
}

$initializer = Join-Path $PSScriptRoot "init-project.ps1"
if (-not (Test-Path -LiteralPath $initializer -PathType Leaf)) {
    throw "Initializer not found: $initializer"
}
$referenceCli = Join-Path $PSScriptRoot "reference-library.ps1"
$refreshCli = Join-Path $PSScriptRoot "refresh-project.ps1"

$useTerminalWizard = (-not $Action) -and (-not $Classic) -and (-not [Console]::IsInputRedirected)
if ($useTerminalWizard) {
    Invoke-TerminalWizard -InitializerPath $initializer -ReferenceCli $referenceCli -RefreshCli $refreshCli
    return
}

Invoke-ScriptedFlow -InitializerPath $initializer -UseClassicMenu (-not $Action)
