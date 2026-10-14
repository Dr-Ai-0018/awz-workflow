param(
    [switch]$KeepArtifacts
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$tempRoot = Join-Path $root "temp"
$tui = Join-Path $PSScriptRoot "awz.ps1"
$batchTui = Join-Path $PSScriptRoot "awz.bat"
$tuiModule = Join-Path $PSScriptRoot "lib/AwzTui.psm1"
$sessionModule = Join-Path $PSScriptRoot "lib/AwzSession.psm1"
$referenceCli = Join-Path $PSScriptRoot "reference-library.ps1"
$refreshCli = Join-Path $PSScriptRoot "refresh-project.ps1"
$dryRunPath = Join-Path $root ("temp/smoke-tui-dryrun-" + [guid]::NewGuid().ToString("N"))
$longDryRunPath = Join-Path $root ("temp/smoke-tui-长路径-" + ("段" * 60) + "-" + [guid]::NewGuid().ToString("N"))
$cancelPath = Join-Path $root ("temp/smoke-tui-cancel-" + [guid]::NewGuid().ToString("N"))
$batchDryRunPath = Join-Path $root ("temp/smoke-tui-bat-" + [guid]::NewGuid().ToString("N"))
$applyPath = Join-Path $root ("temp/smoke-tui-apply-" + [guid]::NewGuid().ToString("N"))
$occupiedPath = Join-Path $root ("temp/smoke-tui-occupied-" + [guid]::NewGuid().ToString("N"))
$readOnlyFixture = Join-Path $root ("temp/smoke-tui-readonly-" + [guid]::NewGuid().ToString("N"))
$invalidJsonCommand = Join-Path $root ("temp/smoke-tui-invalid-json-" + [guid]::NewGuid().ToString("N") + ".ps1")
$blockedJsonCommand = Join-Path $root ("temp/smoke-tui-blocked-json-" + [guid]::NewGuid().ToString("N") + ".ps1")

Import-Module (Join-Path $PSScriptRoot "lib/AwzSafety.psm1") -Force
$mappingProject = Join-Path $readOnlyFixture "mapping-project"
$previousConfigDir = $env:AWZ_CONFIG_DIR
$previousReferenceRoot = $env:AWZ_REFERENCE_ROOT

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw "TUI smoke assertion failed: $Message"
    }
}

function Invoke-TestJsonCommand {
    param([string]$CommandPath, [string[]]$CommandArguments, [int[]]$AcceptedExitCodes = @(0))
    . $tui -RenderDemo | Out-Null
    if ($null -eq $script:SmokeSession) { $script:SmokeSession = $script:AwzSession }
    $script:AwzSession = $script:SmokeSession
    Invoke-AwzJsonCommand -ScriptPath $CommandPath -Arguments $CommandArguments -AcceptedExitCodes $AcceptedExitCodes
}

try {
    & $tui --help | Out-Null
    $tuiRuntime = Import-Module $tuiModule -Force -PassThru

    $tuiSource = Get-Content -LiteralPath $tui -Raw
    $tuiModuleSource = Get-Content -LiteralPath $tuiModule -Raw
    $sessionSource = Get-Content -LiteralPath $sessionModule -Raw
    Assert-True $tuiModuleSource.Contains("Read-Host") "Terminal wizard must use native line editing for text input"
    Assert-True (-not $tuiModuleSource.Contains("[Console]::ReadKey")) "Terminal wizard must not redraw the full screen for every keypress"
    Assert-True $tuiModuleSource.Contains("function Show-AwzTuiLog") "Terminal wizard must retain a dedicated activity-log view"
    Assert-True (-not $tuiModuleSource.Contains('Start-Sleep -Seconds $PauseSeconds')) "Activity logs must not disappear on a timer"
    Assert-True $tuiModuleSource.Contains('按 Enter 继续，P 上一页，B 返回，Q 退出') "Activity logs must require explicit input before leaving"
    Assert-True $tuiModuleSource.Contains(":help 再次查看帮助") "TUI input pages must expose a help semantic"
    Assert-True $tuiModuleSource.Contains(":back 返回") "Text input must expose explicit back commands"
    Assert-True $tuiModuleSource.Contains(":cancel 取消") "Text input must expose explicit cancel commands"
    Assert-True $tuiModuleSource.Contains('ACTIVITY LOG  [$($page + 1)/$pageCount]') "Activity logs must expose pagination state"
    Assert-True $tuiModuleSource.Contains("B 返回上一步") "TUI preview must expose a back semantic"
    Assert-True $tuiModuleSource.Contains('return "__AWZ_APPLY__"') "TUI preview must return an explicit apply token"
    Assert-True $tuiSource.Contains('if ($apply -ne "__AWZ_APPLY__") { return }') "Initialization wizard must only apply an explicit apply token"
    $wizardCalls = [regex]::Matches($tuiSource, '(?m)^function Invoke-InitializationWizard\b').Count
    Assert-True ($wizardCalls -eq 1) "Initialization wizard must have one non-recursive function definition"
    Assert-True (-not $tuiSource.Contains('停留 3 秒')) "Preview copy must not claim timed log dismissal"
    Assert-True (($tuiSource.Split('*>&1').Count - 1) -ge 2) "Initialization wizard must capture every DryRun and apply output stream"
    Assert-True $tuiSource.Contains("function Invoke-AwzJsonCommand") "Control center must consume structured command results"
    Assert-True $sessionSource.Contains("function New-AwzSessionState") "P2 session state module is missing"
    Assert-True $sessionSource.Contains("function Resolve-AwzCoreInvocation") "P2 core adapter boundary is missing"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceBrowser") "Control center is missing the Reference Library browser"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceAdd") "Control center is missing the Reference add flow"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceCheckUpdate") "Control center is missing the Reference update check flow"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceUpdate") "Control center is missing the Reference update flow"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceRemoval") "Control center is missing the Reference removal flow"
    Assert-True $tuiSource.Contains('elseif ($selected -eq "restore") { "RESTORE" }') "Control center restore flow lost its exact confirmation token"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceMapping") "Control center is missing the project mapping view"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceConfigure") "Control center is missing the Reference configure flow"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceProjectActions") "Control center is missing project mapping lifecycle actions"
    Assert-True $tuiSource.Contains("function Invoke-ReferenceDoctor") "Control center is missing Doctor"
    Assert-True $tuiSource.Contains("function Invoke-RefreshCheck") "Control center is missing the safe refresh check"
    Assert-True $tuiSource.Contains("function Get-AwzTransactionOutcome") "Write outcomes must have an explicit transaction classifier"
    Assert-True $tuiSource.Contains("Reference 写入结果未知") "Unknown write results must not claim no modification"
    Assert-True $tuiSource.Contains("function Show-AwzReadOnlyPage") "Read-only pages must have a shared renderer"
    Assert-True $tuiSource.Contains('Select-Object -Skip $start -First $pageSize') "Read-only pages must paginate long content"

    $wizardBackTrace = & {
        . $tui -RenderDemo | Out-Null
        $script:targetCalls = [System.Collections.Generic.List[string]]::new()
        $script:projectCalls = [System.Collections.Generic.List[string]]::new()
        $script:licenseCalls = [System.Collections.Generic.List[string]]::new()
        function Read-AwzTuiText {
            param([string]$Title, [string]$Label, [string]$Value)
            switch ($Title) {
                "项目位置" { $script:targetCalls.Add($Value); if ($script:targetCalls.Count -gt 1) { return "__AWZ_BACK__" }; return "E:\Smoke\draft-target" }
                "项目身份" { $script:projectCalls.Add($Value); if ($script:projectCalls.Count -gt 1) { return "__AWZ_BACK__" }; return "Draft Project" }
                "许可证信息" { $script:licenseCalls.Add($Value); if ($script:licenseCalls.Count -gt 1) { return "__AWZ_BACK__" }; return "Draft Owner" }
                default { return "__AWZ_EXIT__" }
            }
        }
        function Select-AwzTuiOption { return $null }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        function Show-AwzTuiLog { return "__AWZ_BACK__" }
        function Show-AwzTuiPreview { throw "Preview should not be reached in back-chain test" }
        Invoke-InitializationWizard -InitializerPath (Join-Path $root "scripts/init-project.ps1") -InitialMode "New"
        [pscustomobject]@{ TargetCalls = @($script:targetCalls); ProjectCalls = @($script:projectCalls); LicenseCalls = @($script:licenseCalls) }
    }
    Assert-True ($wizardBackTrace.TargetCalls.Count -eq 2) "Wizard back-chain did not revisit target exactly once"
    Assert-True ($wizardBackTrace.ProjectCalls.Count -eq 2) "Wizard back-chain did not revisit project exactly once"
    Assert-True ($wizardBackTrace.LicenseCalls.Count -eq 2) "Wizard back-chain did not revisit license exactly once"
    Assert-True ($wizardBackTrace.ProjectCalls[1] -eq "Draft Project") "Project draft was not preserved across log return"
    Assert-True ($wizardBackTrace.LicenseCalls[1] -eq "Draft Owner") "License draft was not preserved across log return"
    Assert-True ($wizardBackTrace.TargetCalls[1] -eq "E:\Smoke\draft-target") "Target draft was not preserved across project return"

    $applyLogExit = & $tuiRuntime {
        function Show-AwzTuiLog { return "__AWZ_EXIT__" }
        $result = Show-AwzTuiLog -Title "log" -Subtitle "log" -Lines @("apply") -Step "step"
        $result
    }
    Assert-True ($applyLogExit -ceq "__AWZ_EXIT__") "Apply log exit token was not preserved"

    $textInputSemantics = & $tuiRuntime {
        param($inputs)
        $script:inputQueue = [System.Collections.Generic.Queue[string]]::new()
        foreach ($item in $inputs) { $script:inputQueue.Enqueue($item) }
        function Read-AwzTuiInput { param([string]$Prompt) $script:inputQueue.Dequeue() }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        @(
            (Read-AwzTuiText -Title "text" -Label "value" -Step "step"),
            (Read-AwzTuiText -Title "text" -Label "value" -Step "step" -AllowBack),
            (Read-AwzTuiText -Title "text" -Label "value" -Step "step" -AllowBack -ExitOnQuit)
        )
    } @("q", ":back", ":cancel")
    Assert-True ($textInputSemantics[0] -ceq "q") "Literal q must remain valid text input"
    Assert-True ($textInputSemantics[1] -ceq "__AWZ_BACK__") ":back must return the explicit back token"
    Assert-True ($textInputSemantics[2] -ceq "__AWZ_EXIT__") ":cancel must return the explicit cancel token"

    $safeControl = & $tuiRuntime { ConvertTo-AwzSafeText ("ok" + [char]10 + [char]27 + "[31m" + [char]0x202E) }
    Assert-True ($safeControl -eq "ok<U+000A><U+001B>[31m<U+202E>") "Control characters were not rendered as visible text"
    $pagedLog = & $tuiRuntime {
        $script:logInputs = [System.Collections.Generic.Queue[string]]::new()
        $script:logInputs.Enqueue("")
        $script:logInputs.Enqueue("")
        $script:logInputs.Enqueue("")
        $script:logInputs.Enqueue("")
        function Read-AwzTuiInput { param([string]$Prompt) $script:logInputs.Dequeue() }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiLog -Title "log" -Subtitle "log" -Lines (1..50 | ForEach-Object { "line $_" }) -Step "step"
    }
    Assert-True ($pagedLog -ceq "__AWZ_CONTINUE__") "Paginated activity log did not reach its last page"
    $readOnlyLastPage = & {
        . $tui -RenderDemo | Out-Null
        $script:pageInputs = [System.Collections.Generic.Queue[string]]::new()
        1..3 | ForEach-Object { $script:pageInputs.Enqueue("") }
        function Read-AwzTuiInput { param([string]$Prompt) $script:pageInputs.Dequeue() }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer); $script:lastContent = @($Content) }
        Show-AwzReadOnlyPage -Title "page" -Subtitle "page" -Content (1..30 | ForEach-Object { "item $_" }) -Step "step" | Out-Null
        $script:lastContent[-1]
    }
    Assert-True ($readOnlyLastPage -eq "item 30") "Read-only page did not reach its last content item"
    foreach ($case in @(
        @{ Transaction = [pscustomobject]@{ state = "completed"; completed = 2; remaining = 0 }; Expected = "完成" },
        @{ Transaction = [pscustomobject]@{ state = "failed"; completed = 1; remaining = 1 }; Expected = "部分完成" },
        @{ Transaction = [pscustomobject]@{ state = "failed"; completed = 0; remaining = 2 }; Expected = "未执行" },
        @{ Transaction = $null; Expected = "结果未知" }
    )) {
        $outcome = & {
            . $tui -RenderDemo | Out-Null
            Get-AwzTransactionOutcome $args[0]
        } $case.Transaction
        Assert-True ($outcome -ceq $case.Expected) "Transaction outcome classification changed for $($case.Expected)"
    }

    Set-Content -LiteralPath $invalidJsonCommand -Value 'Write-Output "not-json"' -Encoding UTF8
    Set-Content -LiteralPath $blockedJsonCommand -Value 'Write-Output ''{"blockedBy":["fixture blocker"]}''; exit 7' -Encoding UTF8
    $invalidJsonError = & {
        . $tui -RenderDemo | Out-Null
        try { Invoke-AwzJsonCommand -ScriptPath $invalidJsonCommand -Arguments @("list"); "unexpected-success" } catch { $_.Exception.Message }
    }
    Assert-True ($invalidJsonError -match "Unsupported AWZ core script") "Production entry must reject arbitrary scripts before execution"
    $blockedJsonError = & {
        . $tui -RenderDemo | Out-Null
        try { Invoke-AwzJsonCommand -ScriptPath $blockedJsonCommand -Arguments @("list"); "unexpected-success" } catch { $_.Exception.Message }
    }
    Assert-True ($blockedJsonError -match "Unsupported AWZ core script") "Structured output must not allow an unregistered script through the adapter"

    $sessionContract = & {
        Import-Module $sessionModule -Force
        $state = New-AwzSessionState -ReferenceRoot "E:\Smoke\references"
        Set-AwzSessionRoute -State $state -Route "REFERENCE" -Push | Out-Null
        Set-AwzSessionDraft -State $state -Target "E:\Smoke\project" -Project "Smoke" -LicenseOwner "Owner" -Mode "New" -Refresh $false | Out-Null
        $request = New-AwzSessionRequest -State $state
        $allowed = Resolve-AwzCoreInvocation -ScriptPath $referenceCli -Arguments @("list") -AllowedScriptPaths @($referenceCli)
        [pscustomobject]@{
            Route = $state.Route
            BackStack = $state.BackStack.Count
            Draft = $state.Draft.Project
            RequestId = [bool]$request.RequestId
            Scope = [bool]$request.ScopeFingerprint
            Operation = $allowed.Operation
        }
    }
    Assert-True ($sessionContract.Route -eq "REFERENCE" -and $sessionContract.BackStack -eq 1) "Session route/back stack contract changed"
    Assert-True ($sessionContract.Draft -eq "Smoke" -and $sessionContract.RequestId -and $sessionContract.Scope) "Session draft/request scope contract changed"
    Assert-True ($sessionContract.Operation -eq "reference.list") "Core adapter did not resolve the allowlisted action"

    $applyDecision = & $tuiRuntime {
        function Read-AwzTuiInput { param([string]$Prompt) "A" }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiPreview -PreviewLines @("DryRun: smoke") -Target "E:\Smoke" -Project "Smoke" -SelectedMode "Existing" -Refresh $false
    }
    Assert-True ($applyDecision -ceq "__AWZ_APPLY__") "TUI preview did not return the explicit apply token"
    $backDecision = & $tuiRuntime {
        function Read-AwzTuiInput { param([string]$Prompt) "B" }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiPreview -PreviewLines @("DryRun: smoke") -Target "E:\Smoke" -Project "Smoke" -SelectedMode "New" -Refresh $false
    }
    Assert-True ($backDecision -ceq "__AWZ_BACK__") "TUI preview did not preserve an explicit back decision"
    $logContinue = & $tuiRuntime {
        function Read-AwzTuiInput { param([string]$Prompt) "" }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiLog -Title "log" -Subtitle "log" -Lines @("DryRun: smoke") -Step "step"
    }
    Assert-True ($logContinue -ceq "__AWZ_CONTINUE__") "Activity log did not continue only after explicit input"
    $logBack = & $tuiRuntime {
        function Read-AwzTuiInput { param([string]$Prompt) "B" }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiLog -Title "log" -Subtitle "log" -Lines @("DryRun: smoke") -Step "step"
    }
    Assert-True ($logBack -ceq "__AWZ_BACK__") "Activity log did not preserve an explicit back decision"
    $logExit = & $tuiRuntime {
        function Read-AwzTuiInput { param([string]$Prompt) "Q" }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        Show-AwzTuiLog -Title "log" -Subtitle "log" -Lines @("DryRun: smoke") -Step "step"
    }
    Assert-True ($logExit -ceq "__AWZ_EXIT__") "Activity log did not preserve an explicit exit decision"
    $tuiRuntime = Import-Module $tuiModule -Force -PassThru

    $demo = @(& $tui -RenderDemo)
    $demoText = $demo -join "`n"
    Assert-True ($demo.Count -eq 19) "Rendered terminal wizard frame height changed unexpectedly"
    Assert-True ($demo[0].StartsWith("╭") -and $demo[-1].StartsWith("╰")) "Rendered TUI frame borders are incomplete"
    foreach ($token in @("AWZ WORKFLOW", "HOME [控制中心]", "[1]  创建新项目", "[2]  接入已有项目", "[3]  Reference Library", "[4]  安全刷新检查", "[5]  Doctor", "输入编号")) {
        Assert-True $demoText.Contains($token) "Rendered TUI frame is missing: $token"
    }

    $emojiWidth = & $tuiRuntime { Get-AwzDisplayWidth "A中👩‍💻❤️🇨🇳" }
    Assert-True ($emojiWidth -eq 9) "Emoji/CJK display width changed: $emojiWidth"
    $limitedEmoji = & $tuiRuntime { Limit-AwzDisplayText -Text "前缀👩‍💻🇨🇳后缀" -MaxWidth 9 }
    Assert-True ($limitedEmoji -ceq "前缀👩‍💻🇨🇳…") "Emoji truncation split a grapheme cluster: $limitedEmoji"
    $narrowFrame = @(New-AwzTuiFrame -Title "窄窗口" -Subtitle "中文与 emoji 👩‍💻" -Content @("路径 " + ("长" * 30)) -Width 48 -BodyHeight 2)
    foreach ($line in $narrowFrame) {
        $lineWidth = & $tuiRuntime { param($Value) Get-AwzDisplayWidth $Value } $line
        Assert-True ($lineWidth -eq 48) "Narrow frame line width changed: $lineWidth"
    }

    $batchDemo = @(& $batchTui -RenderDemo)
    Assert-True ($LASTEXITCODE -eq 0) "BAT TUI demo render failed"
    Assert-True (($batchDemo -join "`n").Contains("PROJECT CONTROL")) "BAT did not render the full-screen TUI frame"

    & $tui -Action init -TargetPath $dryRunPath -ProjectName "AWZ TUI DryRun" -DryRunOnly
    Assert-True (-not (Test-Path -LiteralPath $dryRunPath)) "PowerShell DryRunOnly created the target"

    & $tui -Action init -TargetPath $longDryRunPath -ProjectName "天云验收 👩‍💻" -DryRunOnly
    Assert-True (-not (Test-Path -LiteralPath $longDryRunPath)) "Long Unicode path DryRunOnly created the target"

    $closedInput = @("q" | & $tui -Classic *>&1) -join "`n"
    Assert-True $closedInput.Contains("输入已关闭，安全退出。") "Closed stdin did not exit the Classic flow safely"

    $cancelOutput = @("n" | & $tui -Action init -TargetPath $cancelPath -ProjectName "AWZ TUI Cancel" *>&1) -join "`n"
    Assert-True $cancelOutput.Contains("已取消，未执行写入。") "Closed confirmation did not report a safe cancellation"
    Assert-True (-not (Test-Path -LiteralPath $cancelPath)) "Cancelled initialization created the target"

    & $batchTui -Action init -TargetPath $batchDryRunPath -ProjectName "AWZ TUI Batch" -DryRunOnly
    Assert-True ($LASTEXITCODE -eq 0) "BAT TUI dry-run failed"
    Assert-True (-not (Test-Path -LiteralPath $batchDryRunPath)) "BAT DryRunOnly created the target"

    & $tui -Action init -TargetPath $applyPath -ProjectName "AWZ TUI Apply" -Yes
    Assert-True (Test-Path -LiteralPath (Join-Path $applyPath ".git")) "TUI apply did not initialize Git"
    Assert-True (Test-Path -LiteralPath (Join-Path $applyPath "README.md")) "TUI apply did not write README"

    $configDir = Join-Path $readOnlyFixture "config"
    $referenceRoot = Join-Path $readOnlyFixture "references"
    New-Item -ItemType Directory -Path $configDir, $referenceRoot -Force | Out-Null
    $env:AWZ_CONFIG_DIR = $configDir
    $env:AWZ_REFERENCE_ROOT = $referenceRoot

    $listResult = Invoke-TestJsonCommand $referenceCli @("list")
    Assert-True ($listResult.exitCode -eq 0) "Structured Reference Library list failed"
    Assert-True ($listResult.operation -eq "reference.list") "Reference list returned the wrong operation contract"
    Assert-True ($listResult.data.references.Count -eq 0) "Isolated Reference list unexpectedly returned real entries"

    $doctorResult = Invoke-TestJsonCommand $referenceCli @("doctor")
    Assert-True ($doctorResult.exitCode -eq 0) "Structured Reference Library Doctor failed"
    Assert-True ($doctorResult.operation -eq "reference.doctor") "Doctor returned the wrong operation contract"
    Assert-True ($doctorResult.data.referenceRoot -eq $referenceRoot) "Doctor escaped the isolated reference root"

    New-Item -ItemType Directory -Path (Join-Path $mappingProject ".awz") -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $mappingProject ".awz/references.json") -Value '{"schemaVersion":1,"references":[{"id":"missing-fixture","purpose":"smoke mapping","required":true,"notes":""}]}' -Encoding UTF8
    $mappingResult = Invoke-TestJsonCommand $referenceCli @("status", "--project", $mappingProject)
    Assert-True ($mappingResult.exitCode -eq 0) "Structured project mapping status failed"
    Assert-True ($mappingResult.data.projectMappingEntries.Count -eq 1) "Project mapping entry was not exposed"
    Assert-True ($mappingResult.data.projectMappingEntries[0].status -eq "unresolved") "Unresolved project mapping status changed"
    Assert-True ($mappingResult.data.projectMappingEntries[0].purpose -eq "smoke mapping") "Project mapping purpose was lost"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $mappingProject "docs/references/reference-context.md"))) "Mapping status generated context"

    $contextArguments = @("context", "--project", $mappingProject)
    $contextPreview = Invoke-TestJsonCommand $referenceCli ($contextArguments + @("--dry-run")) @(0, 1)
    Assert-True ($contextPreview.exitCode -eq 1) "Required unresolved context must preserve exit 1"
    $contextApplied = Invoke-TestJsonCommand $referenceCli ($contextArguments + @("--plan-hash", $contextPreview.plan.planHash)) @(0, 1)
    Assert-True ($contextApplied.exitCode -eq 1 -and $contextApplied.data.transaction.state -eq "completed") "Completed context write with exit 1 lost its receipt"
    Assert-True ($contextApplied.plan.planHash -ceq $contextPreview.plan.planHash) "Adapter changed the core planHash"
    Assert-True (Test-Path -LiteralPath $contextApplied.data.output -PathType Leaf) "Context receipt claims a write without the output file"

    $missingReferenceRoot = Join-Path $readOnlyFixture "missing-references"
    $env:AWZ_REFERENCE_ROOT = $missingReferenceRoot
    $blockedDoctorResult = Invoke-TestJsonCommand $referenceCli @("doctor") @(0, 1)
    Assert-True ($blockedDoctorResult.exitCode -eq 1) "Doctor did not preserve its structured problem exit code"
    Assert-True ($blockedDoctorResult.operation -eq "reference.doctor") "Problem Doctor output was not structured JSON"
    Assert-True (-not [bool]$blockedDoctorResult.data.rootExists) "Problem Doctor unexpectedly created the missing root"
    $env:AWZ_REFERENCE_ROOT = $referenceRoot

    $refreshResult = Invoke-TestJsonCommand $refreshCli @("--target", $applyPath, "--dry-run")
    Assert-True ($refreshResult.exitCode -eq 0) "Structured refresh DryRun failed"
    Assert-True ($refreshResult.operation -eq "project.refresh") "Refresh returned the wrong operation contract"
    Assert-True ([bool]$refreshResult.dryRun) "Refresh check was not a DryRun"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $applyPath "docs/agent-room/.awz-manifest.json"))) "Refresh check wrote a manifest"

    Add-Content -LiteralPath (Join-Path $applyPath "AGENTS.md") -Value "local smoke change" -Encoding UTF8
    $conflictRefreshResult = Invoke-TestJsonCommand $refreshCli @("--target", $applyPath, "--dry-run") @(0, 2)
    Assert-True ($conflictRefreshResult.exitCode -eq 2) "Refresh conflict did not preserve exit code 2"
    Assert-True ($conflictRefreshResult.plan.blockedBy.Count -gt 0) "Refresh conflict omitted structured blockers"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $applyPath "docs/agent-room/.awz-manifest.json"))) "Blocked refresh wrote a manifest"

    New-Item -ItemType Directory -Path $occupiedPath | Out-Null
    Set-Content -LiteralPath (Join-Path $occupiedPath "valuable.txt") -Value "preserve me" -Encoding UTF8
    $occupiedRejected = $false
    try {
        & $tui -Action init -TargetPath $occupiedPath -ProjectName "Must Not Merge" -DryRunOnly
    }
    catch {
        $occupiedRejected = $true
    }
    Assert-True $occupiedRejected "TUI accepted an occupied target in New mode"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $occupiedPath "README.md"))) "Rejected TUI target was modified"

    Write-Host "AWZ TUI smoke passed"
}
finally {
    $env:AWZ_CONFIG_DIR = $previousConfigDir
    $env:AWZ_REFERENCE_ROOT = $previousReferenceRoot
    if (-not $KeepArtifacts) {
        foreach ($path in @($dryRunPath, $longDryRunPath, $cancelPath, $batchDryRunPath, $applyPath, $occupiedPath, $readOnlyFixture, $invalidJsonCommand, $blockedJsonCommand)) {
            if (Test-Path -LiteralPath $path) {
                if ((Get-Item -LiteralPath $path).PSIsContainer) {
                    Remove-AwzSafeTree -Path $path -AllowedRoot $tempRoot
                }
                else {
                    Remove-Item -LiteralPath $path -Force
                }
            }
        }
    }
}
