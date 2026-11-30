Set-StrictMode -Version Latest

function Get-AwzSessionScopeFingerprint {
    param(
        [string]$TargetPath = "",
        [string]$ReferenceRoot = ""
    )

    $payload = [ordered]@{
        target = if ($TargetPath) { [System.IO.Path]::GetFullPath($TargetPath) } else { "" }
        referenceRoot = if ($ReferenceRoot) { [System.IO.Path]::GetFullPath($ReferenceRoot) } else { "" }
        configDirectory = [string]$env:AWZ_CONFIG_DIR
        referenceRootOverride = [string]$env:AWZ_REFERENCE_ROOT
    }
    $json = $payload | ConvertTo-Json -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $hash = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $hash.ComputeHash($bytes)
    }
    finally {
        $hash.Dispose()
    }
    return ([System.BitConverter]::ToString($digest) -replace "-", "").ToLowerInvariant()
}

function New-AwzSessionState {
    param([string]$ReferenceRoot = "")

    $scope = Get-AwzSessionScopeFingerprint -ReferenceRoot $ReferenceRoot
    return [pscustomobject]@{
        SchemaVersion = 1
        Route = "HOME"
        BackStack = [System.Collections.Generic.List[string]]::new()
        # Focus stays inert until cursor navigation exists (P4); numbered input has no focus distinct from selection.
        Focus = "menu"
        # Last chosen option per route; a value missing from the current options is ignored by the renderer.
        Selection = @{}
        # In-progress form input per form key; owned by the form handler and cleared when it leaves.
        FormDrafts = @{}
        ProjectContext = [pscustomobject]@{
            TargetPath = ""
            ProjectName = ""
            Mode = ""
        }
        LibraryContext = [pscustomobject]@{
            ReferenceRoot = $ReferenceRoot
            SelectedId = ""
        }
        Draft = [pscustomobject]@{
            Target = ""
            Project = ""
            LicenseOwner = ""
            Mode = ""
            Refresh = $false
        }
        ActivePlan = $null
        LastResult = $null
        RequestId = [guid]::NewGuid().ToString()
        ScopeFingerprint = $scope
    }
}

function Set-AwzSessionRoute {
    param(
        [Parameter(Mandatory)] [pscustomobject]$State,
        [Parameter(Mandatory)] [string]$Route,
        [switch]$Push
    )

    if ($Push -and $State.Route -ne $Route) {
        [void]$State.BackStack.Add([string]$State.Route)
    }
    $State.Route = $Route
    return $State
}

function Pop-AwzSessionRoute {
    param([Parameter(Mandatory)] [pscustomobject]$State)

    if ($State.BackStack.Count -eq 0) {
        return $null
    }
    $previous = $State.BackStack[$State.BackStack.Count - 1]
    $State.BackStack.RemoveAt($State.BackStack.Count - 1)
    $State.Route = $previous
    return $previous
}

function Set-AwzSessionDraft {
    param(
        [Parameter(Mandatory)] [pscustomobject]$State,
        [string]$Target,
        [string]$Project,
        [string]$LicenseOwner,
        [string]$Mode,
        [bool]$Refresh
    )

    if ($PSBoundParameters.ContainsKey("Target")) { $State.Draft.Target = $Target }
    if ($PSBoundParameters.ContainsKey("Project")) { $State.Draft.Project = $Project }
    if ($PSBoundParameters.ContainsKey("LicenseOwner")) { $State.Draft.LicenseOwner = $LicenseOwner }
    if ($PSBoundParameters.ContainsKey("Mode")) { $State.Draft.Mode = $Mode }
    if ($PSBoundParameters.ContainsKey("Refresh")) { $State.Draft.Refresh = $Refresh }
    return $State
}

function Set-AwzSessionProjectContext {
    param(
        [Parameter(Mandatory)] [pscustomobject]$State,
        [string]$TargetPath,
        [string]$ProjectName,
        [string]$Mode
    )

    $State.ProjectContext.TargetPath = $TargetPath
    $State.ProjectContext.ProjectName = $ProjectName
    $State.ProjectContext.Mode = $Mode
    Update-AwzSessionScope -State $State
    return $State
}

function Set-AwzSessionLibraryContext {
    param([Parameter(Mandatory)] [pscustomobject]$State, [string]$ReferenceRoot)
    if ($State.LibraryContext.ReferenceRoot -cne $ReferenceRoot) {
        # Reference ids belong to one library; never carry a selection into another root.
        $State.LibraryContext.SelectedId = ""
    }
    $State.LibraryContext.ReferenceRoot = $ReferenceRoot
    Update-AwzSessionScope -State $State
    return $State
}

function Get-AwzSessionSelection {
    param([Parameter(Mandatory)] [pscustomobject]$State, [Parameter(Mandatory)] [string]$Route)
    if ($State.Selection.ContainsKey($Route)) { return [string]$State.Selection[$Route] }
    return ""
}

function Set-AwzSessionSelection {
    param([Parameter(Mandatory)] [pscustomobject]$State, [Parameter(Mandatory)] [string]$Route, [string]$Value)
    $State.Selection[$Route] = $Value
}

function Get-AwzSessionFormDraft {
    param([Parameter(Mandatory)] [pscustomobject]$State, [Parameter(Mandatory)] [string]$Form)
    if (-not $State.FormDrafts.ContainsKey($Form)) { $State.FormDrafts[$Form] = @{} }
    return $State.FormDrafts[$Form]
}

function Clear-AwzSessionFormDraft {
    param([Parameter(Mandatory)] [pscustomobject]$State, [Parameter(Mandatory)] [string]$Form)
    $State.FormDrafts.Remove($Form)
}

function Set-AwzSessionPlanStale {
    param([Parameter(Mandatory)] [pscustomobject]$State)
    if ($null -ne $State.ActivePlan -and $State.ActivePlan.Status -in @("ready", "blocked")) {
        $State.ActivePlan.Status = "stale"
    }
}

function Update-AwzSessionScope {
    param([Parameter(Mandatory)] [pscustomobject]$State)
    $scope = Get-AwzSessionScopeFingerprint -TargetPath $State.ProjectContext.TargetPath -ReferenceRoot $State.LibraryContext.ReferenceRoot
    if ($scope -cne $State.ScopeFingerprint) {
        Set-AwzSessionPlanStale -State $State
        $State.LastResult = $null
        $State.ScopeFingerprint = $scope
        $State.RequestId = [guid]::NewGuid().ToString()
    }
}

function New-AwzSessionRequest {
    param([Parameter(Mandatory)] [pscustomobject]$State)

    Update-AwzSessionScope -State $State
    $State.RequestId = [guid]::NewGuid().ToString()
    return [pscustomobject]@{
        RequestId = $State.RequestId
        ScopeFingerprint = $State.ScopeFingerprint
    }
}

function Test-AwzSessionResultScope {
    param(
        [Parameter(Mandatory)] [pscustomobject]$State,
        [Parameter(Mandatory)] [string]$RequestId,
        [Parameter(Mandatory)] [string]$ScopeFingerprint
    )

    Update-AwzSessionScope -State $State
    return ($State.RequestId -ceq $RequestId -and $State.ScopeFingerprint -ceq $ScopeFingerprint)
}

function Get-AwzSessionInvocationKey {
    param([Parameter(Mandatory)] $Invocation)
    $parameters = [System.Collections.Generic.List[string]]::new()
    for ($index = 0; $index -lt $Invocation.Arguments.Count; $index++) {
        $argument = $Invocation.Arguments[$index]
        if ($argument -ceq "--dry-run") { continue }
        if ($argument -ceq "--plan-hash") { $index++; continue }
        $parameters.Add($argument)
    }
    # This is request identity, never a replacement for the core's planHash.
    return ([ordered]@{ script = $Invocation.ScriptPath; operation = $Invocation.Operation; arguments = $parameters.ToArray() } | ConvertTo-Json -Compress)
}

function Start-AwzSessionInvocation {
    param([Parameter(Mandatory)] [pscustomobject]$State, [Parameter(Mandatory)] $Invocation)
    if ($Invocation.TargetPath) {
        Set-AwzSessionProjectContext -State $State -TargetPath $Invocation.TargetPath -ProjectName $State.ProjectContext.ProjectName -Mode $State.ProjectContext.Mode | Out-Null
    }
    Update-AwzSessionScope -State $State
    if ($Invocation.DryRun) { Set-AwzSessionPlanStale -State $State }
    if ($Invocation.Writable -and -not $Invocation.DryRun) {
        $plan = $State.ActivePlan
        if ($null -eq $plan) { throw "AWZ apply requires a session DryRun preview." }
        if ($plan.ScopeFingerprint -cne $State.ScopeFingerprint -or $plan.InvocationKey -cne (Get-AwzSessionInvocationKey $Invocation)) {
            Set-AwzSessionPlanStale -State $State
            throw "AWZ plan is stale; scope or parameters changed. Run DryRun again."
        }
        if ($plan.Status -cne "ready") { throw "AWZ plan is $($plan.Status); run DryRun again." }
        if ($plan.PlanHash -cne $Invocation.PlanHash) {
            Set-AwzSessionPlanStale -State $State
            throw "AWZ plan is stale; planHash does not match the session preview."
        }
        # Consume before dispatch: failure or unknown outcome cannot enable replay.
        $plan.Status = "consumed"
    }
    return New-AwzSessionRequest -State $State
}

function Complete-AwzSessionInvocation {
    param([Parameter(Mandatory)] [pscustomobject]$State, $Invocation, $Request, $Result, [bool]$Accepted = $true)
    if (-not (Test-AwzSessionResultScope -State $State -RequestId $Request.RequestId -ScopeFingerprint $Request.ScopeFingerprint)) {
        throw "AWZ session result is stale; scope or request changed."
    }
    # Observe roots only through the validated core result, without reading config.
    $rootProperty = $Result.data.PSObject.Properties["referenceRoot"]
    if ($Result.operation -ceq "reference.configure" -and -not $Result.dryRun -and $Result.exitCode -eq 0) {
        $rootProperty = $Result.data.config.PSObject.Properties["referenceRoot"]
    }
    if ($null -ne $rootProperty -and $rootProperty.Value -is [string]) {
        Set-AwzSessionLibraryContext -State $State -ReferenceRoot $rootProperty.Value | Out-Null
    }
    $State.LastResult = $Result
    if ($Invocation.Writable -and $Invocation.DryRun -and $null -ne $Result.plan) {
        $blocked = -not $Accepted -or $Result.blockedBy.Count -gt 0 -or $Result.plan.blockedBy.Count -gt 0
        $State.ActivePlan = [pscustomobject]@{
            Status = if ($blocked) { "blocked" } else { "ready" }
            PlanHash = [string]$Result.plan.planHash
            InvocationKey = Get-AwzSessionInvocationKey $Invocation
            RequestId = $Request.RequestId
            ScopeFingerprint = $State.ScopeFingerprint
        }
    }
}

function Resolve-AwzCoreInvocation {
    # Keep the small per-action option table beside validation so its safety rules
    # remain reviewable together. If actions grow, extract the table first;
    # this resolver never executes commands or reimplements business validation.
    param(
        [Parameter(Mandatory)] [string]$ScriptPath,
        [Parameter(Mandatory)] [AllowEmptyString()] [string[]]$Arguments,
        [Parameter(Mandatory)] [string[]]$AllowedScriptPaths
    )

    $resolved = [System.IO.Path]::GetFullPath($ScriptPath)
    $allowed = @($AllowedScriptPaths | ForEach-Object { [System.IO.Path]::GetFullPath($_) })
    if ($resolved -notin $allowed) {
        return $null
    }

    $leaf = [System.IO.Path]::GetFileName($resolved)
    $flags = @()
    $values = @()
    $required = @()
    $repeatable = @()
    $writable = $false
    $start = 0
    if ($leaf -eq "reference-library.ps1") {
        $action = $Arguments[0]
        $options = @{
            list = @(); show = @("--id"); configure = @("--root", "--depth")
            add = @("--id", "--name", "--url", "--category", "--depth", "--tag", "--read-first", "--use-when", "--avoid-when", "--license-url")
            status = @("--project"); doctor = @("--project"); "check-update" = @("--id")
            update = @("--id"); unregister = @("--id"); trash = @("--id")
            restore = @("--trash-id"); map = @("--project", "--id", "--purpose")
            unmap = @("--project", "--id"); context = @("--project", "--output")
        }
        if (-not $options.ContainsKey($action)) {
            throw "Unsupported AWZ Reference action: $action"
        }
        $operation = "reference.$action"
        $start = 1
        $values = @($options[$action])
        $writable = $action -in @("configure", "add", "update", "unregister", "trash", "restore", "map", "unmap", "context")
        if ($writable) { $flags += "--dry-run"; $values += "--plan-hash" }
        if ($action -eq "map") { $flags += "--required" }
        if ($action -eq "check-update") { $flags += "--remote" }
        if ($action -eq "add") {
            $flags += "--allow-local"
            $repeatable = @("--tag", "--read-first", "--use-when", "--avoid-when")
        }
        if ($action -in @("show", "add", "check-update", "update", "unregister", "trash", "map", "unmap")) { $required += "--id" }
        if ($action -eq "add") { $required += "--url" }
        if ($action -eq "configure") { $required += "--root" }
        if ($action -eq "restore") { $required += "--trash-id" }
        if ($action -in @("map", "unmap", "context")) { $required += "--project" }
    }
    elseif ($leaf -eq "refresh-project.ps1") {
        $operation = "project.refresh"
        $values = @("--target")
        $flags = @("--dry-run")
        $required = @("--target", "--dry-run")
    }
    else { throw "Unsupported AWZ core script: $leaf" }

    $seen = @{}
    for ($index = $start; $index -lt $Arguments.Count; $index++) {
        $option = $Arguments[$index]
        if ($option -cnotin ($flags + $values)) { throw "Unsupported AWZ option: $option" }
        if ($seen.ContainsKey($option) -and $option -notin $repeatable) { throw "Duplicate AWZ option: $option" }
        if ($option -in $values) {
            $index++
            if ($index -ge $Arguments.Count -or $Arguments[$index].StartsWith("--") -or ([string]::IsNullOrWhiteSpace($Arguments[$index]) -and $option -notin @("--purpose", "--name"))) {
                throw "Missing AWZ option value: $option"
            }
            $seen[$option] = $Arguments[$index]
        }
        else { $seen[$option] = $true }
    }
    foreach ($option in $required) {
        if (-not $seen.ContainsKey($option)) { throw "Missing required AWZ option: $option" }
    }
    $dryRun = $seen.ContainsKey("--dry-run")
    if ($writable -and ($dryRun -eq $seen.ContainsKey("--plan-hash"))) {
        throw "Reference writes require either --dry-run or --plan-hash."
    }
    if ($seen.ContainsKey("--plan-hash") -and $seen["--plan-hash"] -cnotmatch '^[a-f0-9]{64}$') {
        throw "Invalid AWZ planHash."
    }
    return [pscustomobject]@{
        Operation = $operation; ScriptPath = $resolved; Arguments = @($Arguments)
        DryRun = $dryRun; Writable = $writable
        PlanHash = if ($seen.ContainsKey("--plan-hash")) { $seen["--plan-hash"] } else { $null }
        TargetPath = if ($seen.ContainsKey("--project")) { $seen["--project"] } elseif ($seen.ContainsKey("--target")) { $seen["--target"] } else { "" }
    }
}

Export-ModuleMember -Function @(
    "Get-AwzSessionScopeFingerprint",
    "New-AwzSessionState",
    "Set-AwzSessionRoute",
    "Pop-AwzSessionRoute",
    "Set-AwzSessionDraft",
    "Set-AwzSessionProjectContext",
    "Set-AwzSessionLibraryContext",
    "Get-AwzSessionSelection",
    "Set-AwzSessionSelection",
    "Get-AwzSessionFormDraft",
    "Clear-AwzSessionFormDraft",
    "Set-AwzSessionPlanStale",
    "Update-AwzSessionScope",
    "New-AwzSessionRequest",
    "Test-AwzSessionResultScope",
    "Start-AwzSessionInvocation",
    "Complete-AwzSessionInvocation",
    "Resolve-AwzCoreInvocation"
)
