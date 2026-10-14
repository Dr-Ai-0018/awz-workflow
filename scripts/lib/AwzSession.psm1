Set-StrictMode -Version Latest

function Get-AwzSessionScopeFingerprint {
    param(
        [string]$TargetPath = "",
        [string]$ReferenceRoot = ""
    )

    $payload = [ordered]@{
        target = if ($TargetPath) { [System.IO.Path]::GetFullPath($TargetPath) } else { "" }
        referenceRoot = if ($ReferenceRoot) { [System.IO.Path]::GetFullPath($ReferenceRoot) } else { "" }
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
        Focus = "menu"
        Selection = $null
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
    $State.ScopeFingerprint = Get-AwzSessionScopeFingerprint -TargetPath $TargetPath -ReferenceRoot $State.LibraryContext.ReferenceRoot
    $State.RequestId = [guid]::NewGuid().ToString()
    return $State
}

function New-AwzSessionRequest {
    param([Parameter(Mandatory)] [pscustomobject]$State)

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

    return ($State.RequestId -eq $RequestId -and $State.ScopeFingerprint -eq $ScopeFingerprint)
}

function Resolve-AwzCoreInvocation {
    # Keep the small per-action option table beside validation so its safety rules
    # remain reviewable together. If actions grow, extract the table first;
    # this resolver never executes commands or reimplements business validation.
    param(
        [Parameter(Mandatory)] [string]$ScriptPath,
        [Parameter(Mandatory)] [string[]]$Arguments,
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
            if ($index -ge $Arguments.Count -or [string]::IsNullOrWhiteSpace($Arguments[$index]) -or $Arguments[$index].StartsWith("--")) {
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
    }
}

Export-ModuleMember -Function @(
    "Get-AwzSessionScopeFingerprint",
    "New-AwzSessionState",
    "Set-AwzSessionRoute",
    "Pop-AwzSessionRoute",
    "Set-AwzSessionDraft",
    "Set-AwzSessionProjectContext",
    "New-AwzSessionRequest",
    "Test-AwzSessionResultScope",
    "Resolve-AwzCoreInvocation"
)
