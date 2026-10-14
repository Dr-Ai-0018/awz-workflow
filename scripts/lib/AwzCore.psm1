Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot "AwzSession.psm1")

function Assert-AwzContractObject {
    param($Value, [string[]]$Fields, [string]$Label)
    if ($Value -isnot [pscustomobject]) { throw "Invalid AWZ contract: $Label must be an object." }
    foreach ($field in $Fields) {
        if ($null -eq $Value.PSObject.Properties[$field]) { throw "Invalid AWZ contract: $Label.$field is missing." }
    }
}

function Assert-AwzContractStrings {
    param($Value, [string]$Label)
    if ($Value -isnot [array]) { throw "Invalid AWZ contract: $Label must be an array." }
    foreach ($item in $Value) {
        if ($item -isnot [string]) { throw "Invalid AWZ contract: $Label must contain strings." }
    }
}

function Test-AwzContractInteger {
    param($Value)
    return ($Value -is [int] -or $Value -is [long])
}

function Assert-AwzCoreResult {
    param($Result, $Invocation, [int]$ExitCode)

    Assert-AwzContractObject $Result @("schemaVersion", "operation", "dryRun", "exitCode", "plan", "changes", "warnings", "blockedBy", "recovery", "data") "result"
    if (-not (Test-AwzContractInteger $Result.schemaVersion) -or $Result.schemaVersion -ne 1) { throw "Invalid AWZ contract: schemaVersion." }
    if ($Result.operation -isnot [string] -or $Result.operation -cne $Invocation.Operation) { throw "Invalid AWZ contract: operation mismatch." }
    if ($Result.dryRun -isnot [bool] -or $Result.dryRun -ne $Invocation.DryRun) { throw "Invalid AWZ contract: dryRun mismatch." }
    if (-not (Test-AwzContractInteger $Result.exitCode) -or $Result.exitCode -ne $ExitCode) { throw "Invalid AWZ contract: exitCode mismatch." }
    foreach ($field in @("warnings", "blockedBy", "recovery")) { Assert-AwzContractStrings $Result.$field "result.$field" }
    if ($Result.changes -isnot [array]) { throw "Invalid AWZ contract: changes must be an array." }
    Assert-AwzContractObject $Result.data @() "data"
    if ($ExitCode -eq 0 -and $Result.blockedBy.Count -gt 0) { throw "Invalid AWZ contract: successful result contains blockers." }

    $plan = $Result.plan
    if ($null -ne $plan) {
        Assert-AwzContractObject $plan @("schemaVersion", "operation", "planHash", "changes", "warnings", "blockedBy", "recovery") "plan"
        if (-not (Test-AwzContractInteger $plan.schemaVersion) -or $plan.schemaVersion -ne 1 -or $plan.operation -cne $Invocation.Operation) { throw "Invalid AWZ contract: plan identity." }
        if ($plan.planHash -isnot [string] -or $plan.planHash -cnotmatch '^[a-f0-9]{64}$') { throw "Invalid AWZ contract: planHash." }
        if ($plan.changes -isnot [array]) { throw "Invalid AWZ contract: plan changes." }
        foreach ($change in $plan.changes) { Assert-AwzContractObject $change @("kind", "summary", "target") "change" }
        foreach ($field in @("warnings", "blockedBy", "recovery")) { Assert-AwzContractStrings $plan.$field "plan.$field" }
        if ($ExitCode -eq 0 -and $plan.blockedBy.Count -gt 0) { throw "Invalid AWZ contract: successful plan contains blockers." }
        if ($Result.changes.Count -ne $plan.changes.Count) { throw "Invalid AWZ contract: change count mismatch." }
        if ($Invocation.PlanHash -and $plan.planHash -cne $Invocation.PlanHash) { throw "Invalid AWZ contract: applied planHash mismatch." }
    }
    if ($ExitCode -eq 0 -and ($Invocation.Writable -or $Invocation.DryRun) -and $null -eq $plan) { throw "Invalid AWZ contract: plan is required." }

    $transactionProperty = $Result.data.PSObject.Properties["transaction"]
    if ($null -ne $transactionProperty) {
        $transaction = $transactionProperty.Value
        Assert-AwzContractObject $transaction @("transactionId", "path", "state", "completed", "remaining", "recovery") "transaction"
        foreach ($field in @("transactionId", "path")) {
            if ($transaction.$field -isnot [string] -or [string]::IsNullOrWhiteSpace($transaction.$field)) { throw "Invalid AWZ contract: transaction.$field." }
        }
        if ($transaction.state -cnotin @("planned", "applying", "completed", "failed", "rolled_back")) { throw "Invalid AWZ contract: transaction state." }
        foreach ($field in @("completed", "remaining")) {
            if (-not (Test-AwzContractInteger $transaction.$field) -or $transaction.$field -lt 0) { throw "Invalid AWZ contract: transaction.$field." }
        }
        Assert-AwzContractStrings $transaction.recovery "transaction.recovery"
        if ($Invocation.DryRun) { throw "Invalid AWZ contract: DryRun contains transaction." }
        if ($null -ne $plan -and ([long]$transaction.completed + [long]$transaction.remaining) -ne $plan.changes.Count) { throw "Invalid AWZ contract: transaction count mismatch." }
        if ($transaction.state -ceq "completed" -and $transaction.remaining -ne 0) { throw "Invalid AWZ contract: completed transaction has remaining actions." }
        if ($ExitCode -eq 0 -and $transaction.state -cne "completed") { throw "Invalid AWZ contract: successful transaction is incomplete." }
    }
    elseif ($Invocation.Writable -and -not $Invocation.DryRun -and $ExitCode -eq 0) {
        throw "Invalid AWZ contract: successful apply requires transaction."
    }
}

function Invoke-AwzCoreProcess {
    param($Invocation)
    $commandArguments = @($Invocation.Arguments) + @("--json")
    $output = @(& $Invocation.ScriptPath @commandArguments)
    return [pscustomobject]@{ Text = $output -join "`n"; ExitCode = $LASTEXITCODE }
}

function Invoke-AwzCoreCommand {
    param(
        [Parameter(Mandatory)] [string]$ScriptPath,
        [Parameter(Mandatory)] [AllowEmptyString()] [string[]]$Arguments,
        [int[]]$AcceptedExitCodes = @(0),
        [pscustomobject]$SessionState
    )

    # The caller cannot extend the executable allowlist or supply a shell command.
    $scripts = Split-Path -Parent $PSScriptRoot
    $allowed = @((Join-Path $scripts "reference-library.ps1"), (Join-Path $scripts "refresh-project.ps1"))
    $invocation = Resolve-AwzCoreInvocation -ScriptPath $ScriptPath -Arguments $Arguments -AllowedScriptPaths $allowed
    if ($null -eq $invocation) { throw "Unsupported AWZ core script: $ScriptPath" }
    if (-not (Test-Path -LiteralPath $invocation.ScriptPath -PathType Leaf)) { throw "AWZ command not found: $ScriptPath" }
    $request = if ($null -ne $SessionState) { Start-AwzSessionInvocation -State $SessionState -Invocation $invocation } else { $null }
    $process = Invoke-AwzCoreProcess $invocation
    if ([string]::IsNullOrWhiteSpace($process.Text)) { throw "AWZ command returned no structured output." }
    try { $result = ConvertFrom-Json -InputObject $process.Text -ErrorAction Stop }
    catch { throw "AWZ command returned invalid JSON." }
    Assert-AwzCoreResult -Result $result -Invocation $invocation -ExitCode $process.ExitCode
    if ($null -ne $SessionState) {
        Complete-AwzSessionInvocation -State $SessionState -Invocation $invocation -Request $request -Result $result -Accepted ($process.ExitCode -in $AcceptedExitCodes)
    }
    if ($process.ExitCode -notin $AcceptedExitCodes) {
        # Preserve a valid partial receipt on the error for callers and recovery.
        $reason = @($result.blockedBy) -join "; "
        if (-not $reason) { $reason = "exit code $($process.ExitCode)" }
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($reason), "AwzCoreCommandFailed",
            [System.Management.Automation.ErrorCategory]::InvalidResult, $result)
        throw $errorRecord
    }
    return $result
}

Export-ModuleMember -Function Invoke-AwzCoreCommand
