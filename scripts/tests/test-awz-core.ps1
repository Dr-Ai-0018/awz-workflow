$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $PSScriptRoot
$core = Import-Module (Join-Path $scripts "lib/AwzCore.psm1") -Force -PassThru
$reference = Join-Path $scripts "reference-library.ps1"
$refresh = Join-Path $scripts "refresh-project.ps1"

# Stub only the process boundary; invocation resolution and result validation are real.
& $core {
    $script:Calls = 0
    function script:Invoke-AwzCoreProcess {
        param($Invocation)
        $script:Calls++
        $script:LastInvocation = $Invocation
        [pscustomobject]@{ Text = $script:FixtureText; ExitCode = $script:FixtureExit }
    }
}
$script:checks = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Adapter assertion failed: $Message" }
    $script:checks++
}
function Assert-Rejected {
    param([scriptblock]$Action, [string]$Pattern)
    $message = ""
    try { & $Action | Out-Null } catch { $message = $_.Exception.Message }
    Assert-True ($message -match $Pattern) "Expected $Pattern; got $message"
}
function New-Result {
    param([string]$Operation = "reference.list", [bool]$DryRun = $false, [int]$ExitCode = 0)
    [pscustomobject]@{
        schemaVersion = 1; operation = $Operation; dryRun = $DryRun; exitCode = $ExitCode
        plan = $null; changes = @(); warnings = @(); blockedBy = @(); recovery = @(); data = [pscustomobject]@{}
    }
}
function Add-Plan {
    param($Result)
    $change = [pscustomobject]@{ kind = "write-text"; target = "fixture/context.md"; summary = "fixture" }
    $Result.changes = @($change)
    $Result.plan = [pscustomobject]@{
        schemaVersion = 1; operation = $Result.operation; planHash = ("a" * 64)
        changes = @($change); warnings = @(); blockedBy = @(); recovery = @()
    }
}
function Set-Fixture {
    param($Result)
    & $core { param($Text, $Code) $script:FixtureText = $Text; $script:FixtureExit = $Code } ($Result | ConvertTo-Json -Depth 20 -Compress) $Result.exitCode
}

try {
    foreach ($case in @(
        @{ Path = (Join-Path $scripts "unknown.ps1"); Args = @("list") },
        @{ Path = $reference; Args = @("purge", "--id", "x") },
        @{ Path = $reference; Args = @("list", "--project", "x") },
        @{ Path = $reference; Args = @("show", "--id") },
        @{ Path = $reference; Args = @("show", "--id", "x", "--id", "y") },
        @{ Path = $reference; Args = @("trash", "--id", "x") },
        @{ Path = $reference; Args = @("trash", "--id", "x", "--dry-run", "--plan-hash", ("a" * 64)) },
        @{ Path = $reference; Args = @("list", "--json") },
        @{ Path = $refresh; Args = @("--target", "fixture", "--dry-run", "--apply") },
        @{ Path = $refresh; Args = @("--target", "fixture", "--dry-run", "--workflow-root", "other") },
        @{ Path = $refresh; Args = @("--target", "fixture") }
    )) {
        Assert-Rejected { Invoke-AwzCoreCommand -ScriptPath $case.Path -Arguments $case.Args } "Unsupported|Missing|Duplicate|require"
    }
    Assert-True ((& $core { $script:Calls }) -eq 0) "Rejected invocations reached the process boundary"

    & $core { $script:FixtureText = "not-json"; $script:FixtureExit = 0 }
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("list") } "invalid JSON"
    & $core { $script:FixtureText = "" }
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("list") } "no structured output"
    foreach ($json in @("null", "[]", '"text"', '{"schemaVersion":1}')) {
        & $core { param($Text) $script:FixtureText = $Text } $json
        Assert-Rejected { Invoke-AwzCoreCommand $reference @("list") } "contract"
    }
    foreach ($mutation in @(
        { param($r) $r.schemaVersion = 2 },
        { param($r) $r.schemaVersion = "1" },
        { param($r) $r.operation = "reference.show" },
        { param($r) $r.dryRun = "false" },
        { param($r) $r.dryRun = $true },
        { param($r) $r.exitCode = 1 },
        { param($r) $r.blockedBy = "block" },
        { param($r) $r.blockedBy = @(1) },
        { param($r) $r.blockedBy = @("block") },
        { param($r) $r.recovery = @($null) },
        { param($r) $r.changes = $null },
        { param($r) $r.data = @() }
    )) {
        $result = New-Result
        & $mutation $result
        Set-Fixture $result
        & $core { $script:FixtureExit = 0 }
        Assert-Rejected { Invoke-AwzCoreCommand $reference @("list") } "contract"
    }
    $result = New-Result "reference.doctor" $false 1
    Set-Fixture $result
    $doctor = Invoke-AwzCoreCommand $reference @("doctor") -AcceptedExitCodes @(0, 1)
    Assert-True ($doctor.exitCode -eq 1) "Doctor diagnostic exit was lost"
    $result.blockedBy = @("fixture blocker")
    Set-Fixture $result
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("doctor") } "fixture blocker"

    $result = New-Result "project.refresh" $true 2
    Add-Plan $result
    $result.plan.blockedBy = @("local conflict")
    $result.blockedBy = @("local conflict")
    Set-Fixture $result
    $conflict = Invoke-AwzCoreCommand $refresh @("--target", "fixture", "--dry-run") -AcceptedExitCodes @(0, 2)
    Assert-True ($conflict.exitCode -eq 2 -and $conflict.plan.blockedBy[0] -eq "local conflict") "Refresh conflict was lost"

    $result = New-Result "reference.context" $false 1
    Add-Plan $result
    $result.data | Add-Member transaction ([pscustomobject]@{
        transactionId = "fixture"; path = "fixture/receipt.json"; state = "completed"
        completed = 1; remaining = 0; recovery = @()
    })
    Set-Fixture $result
    $written = Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) -AcceptedExitCodes @(0, 1)
    Assert-True ($written.exitCode -eq 1 -and $written.data.transaction.completed -eq 1) "Context non-zero completed receipt was lost"
    Assert-True ($written.plan.planHash -ceq ("a" * 64)) "Core planHash was changed"
    foreach ($mutation in @(
        { param($r) $r.plan.planHash = "b" * 64 },
        { param($r) $r.plan.schemaVersion = 2 },
        { param($r) $r.plan.operation = "reference.map" },
        { param($r) $r.plan.blockedBy = "block" },
        { param($r) $r.data.transaction.completed = -1 },
        { param($r) $r.data.transaction.completed = "1" },
        { param($r) $r.data.transaction.remaining = 1 },
        { param($r) $r.data.transaction.state = "unknown" },
        { param($r) $r.data.transaction.path = "" }
    )) {
        $copy = $result | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        & $mutation $copy
        Set-Fixture $copy
        Assert-Rejected { Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) -AcceptedExitCodes @(0, 1) } "contract"
    }
    $result.data.transaction.state = "failed"
    $result.data.transaction.completed = 0
    $result.data.transaction.remaining = 1
    $result.blockedBy = @("write failed")
    Set-Fixture $result
    $receiptError = $null
    try { Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) | Out-Null }
    catch {
        $receiptError = $_
    }
    Assert-True ($null -ne $receiptError -and $receiptError.TargetObject.data.transaction.remaining -eq 1) "Rejected exit lost the recovery receipt"

    $result.exitCode = 0
    $result.blockedBy = @()
    Set-Fixture $result
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) } "successful transaction is incomplete"
    $result.data.transaction.state = "completed"
    $result.data.transaction.completed = 1
    $result.data.transaction.remaining = 0
    Set-Fixture $result
    $completed = Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64))
    Assert-True ($completed.data.transaction.state -eq "completed") "Successful apply receipt was rejected"
    $result.data = [pscustomobject]@{}
    Set-Fixture $result
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) } "requires transaction"
    $result.plan = $null
    Set-Fixture $result
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("context", "--project", "fixture", "--plan-hash", ("a" * 64)) } "plan is required"

    $result = New-Result "reference.add" $true
    Add-Plan $result
    Set-Fixture $result
    Invoke-AwzCoreCommand $reference @("add", "--id", "fixture", "--url", "C:\fixture source", "--name", 'literal ; $() name', "--allow-local", "--tag", "one", "--tag", "two", "--dry-run") | Out-Null
    $invocation = & $core { $script:LastInvocation }
    Assert-True ($invocation.Arguments -ccontains 'literal ; $() name') "Arguments were reinterpreted as shell text"
    $result.data | Add-Member transaction ([pscustomobject]@{ transactionId = "fixture"; path = "fixture"; state = "completed"; completed = 1; remaining = 0; recovery = @() })
    Set-Fixture $result
    Assert-Rejected { Invoke-AwzCoreCommand $reference @("add", "--id", "fixture", "--url", "fixture", "--dry-run") } "DryRun contains transaction"
    Write-Host "AWZ core adapter tests passed ($script:checks assertions)"
}
finally {
    # Restore the real process boundary for any later tests in this session.
    Import-Module (Join-Path $scripts "lib/AwzCore.psm1") -Force
}
