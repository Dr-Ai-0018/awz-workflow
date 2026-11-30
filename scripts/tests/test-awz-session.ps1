$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $PSScriptRoot
$tui = Join-Path $scripts "awz.ps1"
$reference = Join-Path $scripts "reference-library.ps1"
. $tui -RenderDemo | Out-Null
$core = Get-Module AwzCore
$previousConfig = $env:AWZ_CONFIG_DIR
$previousRoot = $env:AWZ_REFERENCE_ROOT
$script:checks = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Session assertion failed: $Message" }
    $script:checks++
}
function Assert-Rejected {
    param([scriptblock]$Action, [string]$Pattern)
    $message = ""
    try { & $Action | Out-Null } catch { $message = $_.Exception.Message }
    Assert-True ($message -match $Pattern) "Expected $Pattern; got $message"
}
function Reset-Session {
    $script:AwzSession = New-AwzSessionState
    & $core { param($State) $script:TestState = $State; $script:Hook = $null; $script:Fault = ""; $script:Block = $false; $script:Exit = 0 } $script:AwzSession
}
function Invoke-Preview {
    param([string[]]$Parameters = @("context", "--project", "E:\fixture one"), [int[]]$Codes = @(0))
    Invoke-AwzJsonCommand $reference ($Parameters + @("--dry-run")) -AcceptedExitCodes $Codes
}
function Invoke-Apply {
    param([string[]]$Parameters = @("context", "--project", "E:\fixture one"), [int[]]$Codes = @(0), [string]$Hash = ("a" * 64))
    Invoke-AwzJsonCommand $reference ($Parameters + @("--plan-hash", $Hash)) -AcceptedExitCodes $Codes
}
function Assert-NoDispatch {
    param([scriptblock]$Action, [string]$Pattern)
    $before = & $core { $script:Calls }
    Assert-Rejected $Action $Pattern
    Assert-True ((& $core { $script:Calls }) -eq $before) "Rejected apply reached the core process"
}

& $core {
    $script:Calls = 0
    function script:Invoke-AwzCoreProcess {
        param($Invocation)
        $script:Calls++
        if ($script:Hook) { & $script:Hook $script:TestState $Invocation }
        if ($script:Fault -eq "throw") { throw "fixture process failure" }
        if ($script:Fault -eq "json") { return [pscustomobject]@{ Text = "invalid-json"; ExitCode = 0 } }
        $changes = @([pscustomobject]@{ kind = "write"; target = "fixture"; summary = "fixture" })
        $blockers = if ($script:Block) { @("fixture blocker") } else { @() }
        $plan = [pscustomobject]@{
            schemaVersion = 1; operation = $Invocation.Operation; planHash = ("a" * 64)
            changes = $changes; warnings = @(); blockedBy = @($blockers); recovery = @()
        }
        $data = [pscustomobject]@{}
        if ($Invocation.Writable -and -not $Invocation.DryRun) {
            $data | Add-Member transaction ([pscustomobject]@{
                transactionId = "fixture"; path = "fixture/transaction.json"; state = "completed"
                completed = 1; remaining = 0; recovery = @()
            })
            if ($Invocation.Operation -eq "reference.configure") {
                $data | Add-Member config ([pscustomobject]@{ referenceRoot = "E:\new reference root" })
            }
        }
        $result = [pscustomobject]@{
            schemaVersion = 1; operation = $Invocation.Operation; dryRun = $Invocation.DryRun
            exitCode = $script:Exit; plan = $plan; changes = $changes
            warnings = @(); blockedBy = @($blockers); recovery = @(); data = $data
        }
        [pscustomobject]@{ Text = ($result | ConvertTo-Json -Depth 12 -Compress); ExitCode = $script:Exit }
    }
}

try {
    Reset-Session
    Assert-NoDispatch { Invoke-Apply } "requires a session DryRun"
    $preview = Invoke-Preview
    Assert-True ($script:AwzSession.ActivePlan.Status -eq "ready") "Preview did not become active"
    Assert-True ($script:AwzSession.ActivePlan.PlanHash -ceq $preview.plan.planHash) "Preview hash was replaced"
    Assert-True ($script:AwzSession.ProjectContext.TargetPath -eq "E:\fixture one") "Production project context was not updated"
    $script:AwzSession.Route = "REFERENCE"
    & $core { $script:Hook = { param($State, $Invocation) if ($State.ActivePlan.Status -ne "consumed") { throw "not consumed before dispatch" } } }
    $applied = Invoke-Apply
    Assert-True ($script:AwzSession.ActivePlan.Status -eq "consumed" -and $applied.data.transaction.completed -eq 1) "Apply did not consume the plan"
    Assert-NoDispatch { Invoke-Apply } "consumed"

    foreach ($change in @("project", "root", "environment-root", "environment-config", "parameters", "hash", "cancel")) {
        Reset-Session
        Invoke-Preview | Out-Null
        $parameters = @("context", "--project", "E:\fixture one")
        $hash = "a" * 64
        switch ($change) {
            project { Set-AwzSessionProjectContext $script:AwzSession "E:\other project" | Out-Null }
            root { Set-AwzSessionLibraryContext $script:AwzSession "E:\other library" | Out-Null }
            "environment-root" { $env:AWZ_REFERENCE_ROOT = "E:\environment library" }
            "environment-config" { $env:AWZ_CONFIG_DIR = "E:\environment config" }
            parameters { $parameters += @("--output", "different.md") }
            hash { $hash = "b" * 64 }
            cancel { Set-AwzSessionPlanStale $script:AwzSession }
        }
        Assert-NoDispatch { Invoke-Apply -Parameters $parameters -Hash $hash } "stale"
        Assert-True ($script:AwzSession.ActivePlan.Status -eq "stale") "Changed plan did not stay stale: $change"
        $env:AWZ_REFERENCE_ROOT = $previousRoot
        $env:AWZ_CONFIG_DIR = $previousConfig
    }
    Reset-Session
    & $core { $script:Block = $true; $script:Exit = 1 }
    Invoke-Preview -Codes @(0, 1) | Out-Null
    Assert-True ($script:AwzSession.ActivePlan.Status -eq "blocked") "Blocked preview became ready"
    Assert-NoDispatch { Invoke-Apply } "blocked"
    Reset-Session
    & $core { $script:Exit = 1 }
    Assert-Rejected { Invoke-Preview } "exit code 1"
    Assert-NoDispatch { Invoke-Apply } "blocked"

    foreach ($fault in @("json", "throw")) {
        Reset-Session
        Invoke-Preview | Out-Null
        & $core { param($Fault) $script:Fault = $Fault } $fault
        Assert-Rejected { Invoke-Apply } "invalid JSON|fixture process failure"
        Assert-NoDispatch { Invoke-Apply } "consumed"
        & $core { $script:Fault = "" }
        Invoke-Preview | Out-Null
        Invoke-Apply | Out-Null
        Assert-True ($script:AwzSession.ActivePlan.Status -eq "consumed") "Fresh preview could not recover from unknown outcome"
    }
    foreach ($change in @("project", "root", "request", "environment", "newer-result")) {
        Reset-Session
        & $core {
            param($Change)
            $script:Hook = {
                param($State, $Invocation)
                switch ($Change) {
                    project { Set-AwzSessionProjectContext $State "E:\late project" | Out-Null }
                    root { Set-AwzSessionLibraryContext $State "E:\late root" | Out-Null }
                    request { New-AwzSessionRequest $State | Out-Null }
                    environment { $env:AWZ_CONFIG_DIR = "E:\late environment" }
                    "newer-result" {
                        New-AwzSessionRequest $State | Out-Null
                        $State.LastResult = [pscustomobject]@{ operation = "newer-result" }
                        $State.ActivePlan = [pscustomobject]@{ Status = "ready"; PlanHash = "newer-plan" }
                    }
                }
            }.GetNewClosure()
        } $change
        Assert-Rejected { Invoke-Preview } "session result is stale"
        if ($change -eq "newer-result") {
            Assert-True ($script:AwzSession.LastResult.operation -eq "newer-result" -and $script:AwzSession.ActivePlan.PlanHash -eq "newer-plan") "Late result replaced a newer result or plan"
        }
        else {
            Assert-True ($null -eq $script:AwzSession.LastResult -and $null -eq $script:AwzSession.ActivePlan) "Late result overwrote current session: $change"
        }
        $env:AWZ_CONFIG_DIR = $previousConfig
    }
    Reset-Session
    Invoke-Preview | Out-Null
    & $core { $script:Fault = "json" }
    Assert-Rejected { Invoke-Preview } "invalid JSON"
    Assert-NoDispatch { Invoke-Apply } "stale"

    Reset-Session
    Invoke-Preview | Out-Null
    & $core { $script:Hook = { param($State, $Invocation) Set-AwzSessionProjectContext $State "E:\late apply project" | Out-Null } }
    Assert-Rejected { Invoke-Apply } "session result is stale"
    Assert-True ($script:AwzSession.ActivePlan.Status -eq "consumed" -and $null -eq $script:AwzSession.LastResult) "Late apply result changed consumed state or current result"
    Assert-NoDispatch { Invoke-Apply } "consumed"

    Reset-Session
    $mapParameters = @("map", "--project", "E:\fixture one", "--id", "fixture", "--purpose", "")
    Invoke-Preview $mapParameters | Out-Null
    Invoke-Apply $mapParameters | Out-Null
    Assert-True ($script:AwzSession.ActivePlan.Status -eq "consumed") "Empty optional purpose was rejected or changed request identity"
    Reset-Session
    $requestOne = New-AwzSessionRequest $script:AwzSession
    $requestTwo = New-AwzSessionRequest $script:AwzSession
    Assert-True ($requestOne.RequestId -ne $requestTwo.RequestId) "Same-scope requests reused an ID"
    Invoke-Preview @("configure", "--root", "E:\new reference root") | Out-Null
    Invoke-Apply @("configure", "--root", "E:\new reference root") | Out-Null
    Assert-True ($script:AwzSession.LibraryContext.ReferenceRoot -eq "E:\new reference root") "Configure receipt did not update root context"
    Assert-True ($script:AwzSession.LastResult.operation -eq "reference.configure") "Configure context transition lost its receipt"

    # Exercise cancellation through the production preview handler, not its internals.
    foreach ($choice in @("B", "Q", "EOF")) {
        Reset-Session
        function Read-AwzTuiInput { param($Prompt) if ($choice -ne "EOF") { $choice } }
        function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
        $decision = Invoke-ReferencePlanApply -ReferenceCli $reference -Arguments @("context", "--project", "E:\fixture one") -Title "fixture"
        $expected = if ($choice -eq "B") { "__AWZ_BACK__" } else { "__AWZ_EXIT__" }
        Assert-True ($decision -eq $expected -and $script:AwzSession.ActivePlan.Status -eq "stale") "Cancel left an applicable plan: $choice"
    }
    Reset-Session
    $choice = "A"
    $receipt = Invoke-ReferencePlanApply -ReferenceCli $reference -Arguments @("context", "--project", "E:\fixture one") -Title "fixture"
    Assert-True ($receipt.data.transaction.state -eq "completed" -and $script:AwzSession.ActivePlan.Status -eq "consumed") "Production review/apply flow did not consume the preview"
    Reset-Session
    & $core { $script:Block = $true; $script:Exit = 1 }
    $before = & $core { $script:Calls }
    Assert-Rejected { Invoke-ReferencePlanApply -ReferenceCli $reference -Arguments @("context", "--project", "E:\fixture one") -Title "fixture" -AcceptedExitCodes @(0, 1) } "no applicable plan"
    Assert-True ((& $core { $script:Calls }) -eq ($before + 1)) "Blocked review dispatched apply"

    # Preview B re-opens the depth field; an exhausted queue leaves the form instead of throwing.
    function Read-AwzTuiText { param($Title, $Label, $Value, $Hint, $Step) if ($script:ConfigureInputs.Count) { $script:ConfigureInputs.Dequeue() } else { "__AWZ_EXIT__" } }
    function Show-AwzReadOnlyPage { param($Title, $Subtitle, $Content, $Step) $script:LastPageTitle = $Title; "back" }
    foreach ($choice in @("A", "B", "Q", "EOF")) {
        Reset-Session
        $script:ConfigureInputs = [System.Collections.Generic.Queue[string]]::new()
        $script:ConfigureInputs.Enqueue("E:\new reference root")
        $script:ConfigureInputs.Enqueue("1")
        $before = & $core { $script:Calls }
        Invoke-ReferenceConfigure -ReferenceCli $reference | Out-Null
        if ($choice -eq "A") {
            Assert-True ($script:AwzSession.ActivePlan.Status -eq "consumed" -and $script:AwzSession.LibraryContext.ReferenceRoot -eq "E:\new reference root") "Production configure did not consume plan and update root"
            Assert-True ($script:LastPageTitle -match "Reference root") "Configure did not render its receipt"
            Assert-True ((& $core { $script:Calls }) -eq ($before + 2)) "Configure did not use preview then apply"
        }
        else {
            Assert-True ($script:AwzSession.ActivePlan.Status -eq "stale" -and (& $core { $script:Calls }) -eq ($before + 1)) "Configure cancellation dispatched apply or kept a ready plan"
        }
    }
    Write-Host "AWZ session tests passed ($script:checks assertions)"
}
finally {
    $env:AWZ_CONFIG_DIR = $previousConfig
    $env:AWZ_REFERENCE_ROOT = $previousRoot
    Import-Module (Join-Path $scripts "lib/AwzCore.psm1") -Force
}
