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
    if ($leaf -eq "reference-library.ps1") {
        $actions = @("list", "show", "configure", "add", "status", "check-update", "update", "unregister", "trash", "restore", "map", "unmap", "context", "doctor")
        $operation = @($Arguments | Where-Object { $_ -notlike "-*" } | Select-Object -First 1)
        if (-not $operation -or $operation -notin $actions) {
            throw "Unsupported AWZ Reference action: $operation"
        }
        return [pscustomobject]@{ Operation = "reference.$operation"; ScriptPath = $resolved; Arguments = @($Arguments) }
    }

    if ($leaf -eq "refresh-project.ps1") {
        if ($Arguments -notcontains "--dry-run" -or $Arguments -notcontains "--target") {
            throw "Refresh adapter only permits --target --dry-run checks."
        }
        return [pscustomobject]@{ Operation = "refresh.check"; ScriptPath = $resolved; Arguments = @($Arguments) }
    }

    throw "Unsupported AWZ core script: $leaf"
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
