$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $PSScriptRoot
$tui = Join-Path $scripts "awz.ps1"
$reference = Join-Path $scripts "reference-library.ps1"
. $tui -RenderDemo | Out-Null
$tuiModule = Get-Module AwzTui
$script:checks = 0
$marker = [string][char]0x2039

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Navigation assertion failed: $Message" }
    $script:checks++
}

# Navigation fixtures: every prompt records what it showed and answers from a queue.
# An exhausted queue answers like the user leaving, so a wrong path ends instead of hanging.
function Reset-Fixture {
    $script:AwzSession = New-AwzSessionState
    $script:TextInputs = [System.Collections.Generic.Queue[string]]::new()
    $script:ChoiceInputs = [System.Collections.Generic.Queue[string]]::new()
    $script:KeyInputs = [System.Collections.Generic.Queue[string]]::new()
    $script:TextSeen = [System.Collections.Generic.List[object]]::new()
    $script:SelectSeen = [System.Collections.Generic.List[object]]::new()
    $script:PagesSeen = [System.Collections.Generic.List[string]]::new()
    $script:Commands = [System.Collections.Generic.List[object]]::new()
    $script:References = @()
}
function Add-Inputs {
    param($Queue, [string[]]$Values)
    foreach ($value in $Values) { $Queue.Enqueue($value) }
}
function Read-AwzTuiText {
    param($Title, $Label, $Value, $Hint, $Step, [switch]$Required, [switch]$AllowBack, [switch]$ExitOnQuit)
    $script:TextSeen.Add([pscustomobject]@{ Label = $Label; Value = [string]$Value; Route = $script:AwzSession.Route })
    if ($script:TextInputs.Count -eq 0) { return "__AWZ_EXIT__" }
    $script:TextInputs.Dequeue()
}
function Select-AwzTuiOption {
    param($Title, $Subtitle, $Options, $Step, [switch]$Compact, [switch]$AllowBack, $SelectedValue)
    $script:SelectSeen.Add([pscustomobject]@{ Selected = [string]$SelectedValue; Route = $script:AwzSession.Route; Depth = $script:AwzSession.BackStack.Count })
    if ($script:ChoiceInputs.Count -eq 0) { return $null }
    $choice = $script:ChoiceInputs.Dequeue()
    if ($choice -eq "Q") { return $null }
    $choice
}
function Read-AwzTuiInput {
    param($Prompt)
    if ($script:KeyInputs.Count -eq 0) { return $null }
    $script:KeyInputs.Dequeue()
}
function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) }
function Show-AwzReadOnlyPage { param($Title, $Subtitle, $Content, $Step) $script:PagesSeen.Add([string]$Step); "back" }
function Invoke-AwzJsonCommand {
    param([string]$ScriptPath, [string[]]$Arguments, [int[]]$AcceptedExitCodes = @(0))
    $script:Commands.Add(@($Arguments))
    $action = $Arguments[0]
    if ($action -eq "list") {
        return [pscustomobject]@{ data = [pscustomobject]@{ references = $script:References; referenceRoot = "E:\fixture root"; configured = $true } }
    }
    if ($action -eq "show") {
        return [pscustomobject]@{ data = [pscustomobject]@{ reference = [pscustomobject]@{ id = $Arguments[2]; name = $Arguments[2]; state = [pscustomobject]@{ status = "ok"; issues = @() } } } }
    }
    $plan = [pscustomobject]@{ planHash = ("a" * 64); changes = @() }
    if ($Arguments -contains "--dry-run") {
        $script:AwzSession.ActivePlan = [pscustomobject]@{ Status = "ready"; PlanHash = $plan.planHash }
        return [pscustomobject]@{ operation = "reference.$action"; plan = $plan; warnings = @(); blockedBy = @(); data = [pscustomobject]@{} }
    }
    $script:AwzSession.ActivePlan.Status = "consumed"
    $transaction = [pscustomobject]@{ path = "fixture/transaction.json"; state = "completed"; completed = 1; remaining = 0 }
    [pscustomobject]@{ operation = "reference.$action"; plan = $plan; data = [pscustomobject]@{ id = "fixture"; transaction = $transaction; config = [pscustomobject]@{ referenceRoot = "E:\fixture root" } } }
}
function Get-AppliedArguments {
    @($script:Commands | Where-Object { $_ -contains "--plan-hash" })
}

# The real option renderer opens on the remembered page and marks the remembered option.
$rendered = & $tuiModule {
    param($Marker)
    $frames = [System.Collections.Generic.List[string]]::new()
    function Show-AwzTuiFrame { param($Title, $Subtitle, $Content, $Step, $Footer) $frames.Add(($Content -join "`n")) }
    function Read-AwzTuiInput { param($Prompt) $script:RenderInputs.Dequeue() }
    $options = @(1..6 | ForEach-Object { [pscustomobject]@{ Label = "Option $_"; Description = "fixture"; Value = "opt$_" } })
    $script:RenderInputs = [System.Collections.Generic.Queue[string]]::new([string[]]@("6"))
    $remembered = Select-AwzTuiOption -Title "t" -Subtitle "s" -Step "x" -Options $options -SelectedValue "opt6"
    $rememberedFrame = $frames[0]
    $frames.Clear()
    $script:RenderInputs = [System.Collections.Generic.Queue[string]]::new([string[]]@("Q"))
    $unknown = Select-AwzTuiOption -Title "t" -Subtitle "s" -Step "x" -Options $options -SelectedValue "missing"
    [pscustomobject]@{ Remembered = $remembered; RememberedFrame = $rememberedFrame; Unknown = $unknown; UnknownFrame = $frames[0] }
} $marker
Assert-True ($rendered.Remembered -eq "opt6") "Remembered option was not selectable on its own page"
Assert-True ($rendered.RememberedFrame.Contains("[6]  Option 6  $marker") -and -not $rendered.RememberedFrame.Contains("[1]")) "Renderer did not open on the remembered page with a marker"
Assert-True ($null -eq $rendered.Unknown -and $rendered.UnknownFrame.Contains("[1]") -and -not $rendered.UnknownFrame.Contains($marker)) "Unknown remembered value was not ignored"

# Route stack follows real page entry and return, and remembers each menu's last choice.
Reset-Fixture
Add-Inputs $script:ChoiceInputs @("Reference", "check-update", "__AWZ_BACK__", "Q")
Add-Inputs $script:TextInputs @("__AWZ_BACK__")
Invoke-TerminalWizard -InitializerPath "unused" -ReferenceCli $reference -RefreshCli "unused"
Assert-True ($script:SelectSeen[0].Route -eq "HOME" -and $script:SelectSeen[0].Depth -eq 0) "Home menu was not rendered at the root route"
Assert-True ($script:SelectSeen[1].Route -eq "REFERENCE" -and $script:SelectSeen[1].Depth -eq 1) "Reference center was not pushed onto the route stack"
Assert-True ($script:TextSeen[0].Route -eq "REFERENCE/CHECK-UPDATE") "Sub-page did not run under its own route"
Assert-True ($script:SelectSeen[2].Route -eq "REFERENCE" -and $script:SelectSeen[2].Selected -eq "check-update") "Back did not return to the reference center with its last choice"
Assert-True ($script:SelectSeen[3].Route -eq "HOME" -and $script:SelectSeen[3].Depth -eq 0 -and $script:SelectSeen[3].Selected -eq "Reference") "Back did not return home with its last choice"
Assert-True ($script:AwzSession.Route -eq "HOME" -and $script:AwzSession.BackStack.Count -eq 0) "Route stack did not unwind after exit"

Reset-Fixture
try { Invoke-AwzRoute -Route "FAULT" -Page { throw "fixture fault" } } catch { $fault = $_.Exception.Message }
Assert-True ($fault -eq "fixture fault" -and $script:AwzSession.Route -eq "HOME" -and $script:AwzSession.BackStack.Count -eq 0) "Route stack did not unwind after a page fault"

# Reference list returns to the reference just viewed; another root forgets it.
Reset-Fixture
$script:References = @(1..6 | ForEach-Object { [pscustomobject]@{ id = "ref-$_"; version = "1"; state = [pscustomobject]@{ status = "ok" } } })
Add-Inputs $script:ChoiceInputs @("ref-6", "Q")
Invoke-ReferenceListBrowser -ReferenceCli $reference | Out-Null
Assert-True ($script:SelectSeen[1].Selected -eq "ref-6" -and $script:AwzSession.LibraryContext.SelectedId -eq "ref-6") "List did not keep the viewed reference selected"
Set-AwzSessionLibraryContext -State $script:AwzSession -ReferenceRoot "E:\other root" | Out-Null
Assert-True ($script:AwzSession.LibraryContext.SelectedId -eq "") "Selection leaked into another reference root"

# Add: back moves one field, invalid depth re-opens only depth, preview B re-opens the last field.
Reset-Fixture
Add-Inputs $script:ChoiceInputs @("public")
Add-Inputs $script:TextInputs @("https://example.invalid/repo.git", "demo", "__AWZ_BACK__", "demo-two", "Demo Name", "general", "0", "2", "2")
Add-Inputs $script:KeyInputs @("B", "A")
Invoke-ReferenceAdd -ReferenceCli $reference | Out-Null
$labels = @($script:TextSeen | ForEach-Object { $_.Label })
Assert-True ($labels[3] -eq "Reference id" -and $script:TextSeen[3].Value -eq "demo") "Back from name did not return to id with its draft"
Assert-True ($script:TextSeen[4].Value -eq "demo-two") "Name default did not follow the corrected id"
Assert-True (@($script:PagesSeen | Where-Object { $_ -match '\[ADD BLOCKED\]' }).Count -eq 1 -and $script:TextSeen[7].Label -eq "Clone depth" -and $script:TextSeen[7].Value -eq "1") "Invalid depth did not re-open only the depth field"
Assert-True ($script:TextSeen[8].Label -eq "Clone depth" -and $script:TextSeen[8].Value -eq "2") "Preview back did not re-open the last field with its value"
$applied = @(Get-AppliedArguments)
Assert-True ($applied.Count -eq 1 -and ($applied[0] -join " ") -match "--id demo-two --name Demo Name .* --depth 2 --plan-hash") "Add applied different input than the reviewed form"
Assert-True (-not $script:AwzSession.FormDrafts.ContainsKey("reference.add")) "Add draft outlived its form"

# Project actions: back from id keeps the project; preview B keeps every map field; ids never cross actions.
Reset-Fixture
Add-Inputs $script:ChoiceInputs @("map", "required", "required", "unmap")
Add-Inputs $script:TextInputs @("E:\proj", "__AWZ_BACK__", "E:\proj", "ref-a", "", "E:\proj")
Add-Inputs $script:KeyInputs @("B", "A")
Invoke-ReferenceProjectActions -ReferenceCli $reference | Out-Null
Assert-True ($script:TextSeen[1].Label -eq "Reference id" -and $script:TextSeen[2].Label -ne "Reference id" -and $script:TextSeen[2].Value -eq "E:\proj") "Back from id did not return to the project with its draft"
Assert-True ($script:SelectSeen[2].Selected -eq "required") "Preview back did not keep the required choice"
$applied = @(Get-AppliedArguments)
Assert-True ($applied.Count -eq 1 -and ($applied[0] -join "|") -ceq "map|--project|E:\proj|--id|ref-a|--purpose||--required|--plan-hash|$('a' * 64)") "Map applied different input than the reviewed form"
Assert-True ($script:SelectSeen[3].Selected -eq "map") "Project action menu did not remember the last action"
Assert-True ($script:TextSeen[5].Value -eq "E:\proj" -and $script:TextSeen[6].Label -eq "Reference id" -and $script:TextSeen[6].Value -eq "") "Unmap did not reuse the project or wrongly prefilled the map id"
Assert-True (-not $script:AwzSession.FormDrafts.ContainsKey("reference.project")) "Project action draft outlived its form"

# Removal: preview B keeps the identifier; another action does not inherit it.
Reset-Fixture
Add-Inputs $script:ChoiceInputs @("trash", "unregister", "Q")
Add-Inputs $script:TextInputs @("ref-x", "ref-x", "__AWZ_BACK__")
Add-Inputs $script:KeyInputs @("B", "TRASH")
Invoke-ReferenceRemoval -ReferenceCli $reference | Out-Null
Assert-True ($script:TextSeen[1].Value -eq "ref-x") "Preview back did not keep the trash identifier"
Assert-True ($script:TextSeen[2].Value -eq "") "Unregister inherited the trash identifier"
$applied = @(Get-AppliedArguments)
Assert-True ($applied.Count -eq 1 -and ($applied[0] -join " ") -match "^trash --id ref-x --plan-hash") "Removal applied different input than the reviewed form"
Assert-True ($script:SelectSeen[1].Selected -eq "trash") "Removal menu did not remember the last action"

# Configure: preview B keeps root and depth; the receipt leaves the form instead of re-opening it.
Reset-Fixture
Add-Inputs $script:TextInputs @("E:\root", "1", "3")
Add-Inputs $script:KeyInputs @("B", "A")
$result = Invoke-ReferenceConfigure -ReferenceCli $reference
Assert-True ($script:TextSeen[2].Value -eq "1" -and $script:TextSeen.Count -eq 3) "Configure preview back or receipt return used the wrong field"
$applied = @(Get-AppliedArguments)
Assert-True ($result -eq "back" -and ($applied[0] -join " ") -match "^configure --root E:\\root --depth 3 --plan-hash") "Configure applied different input or re-opened after its receipt"

# Update: preview B keeps the id; the applied id is the reviewed one.
Reset-Fixture
Add-Inputs $script:TextInputs @("ref-u", "ref-u")
Add-Inputs $script:KeyInputs @("B", "A")
Invoke-ReferenceUpdate -ReferenceCli $reference | Out-Null
$applied = @(Get-AppliedArguments)
Assert-True ($script:TextSeen[1].Value -eq "ref-u" -and $applied.Count -eq 1 -and ($applied[0] -join " ") -match "^update --id ref-u --plan-hash") "Update preview back lost its id or applied different input"
Assert-True (-not $script:AwzSession.FormDrafts.ContainsKey("reference.update")) "Update draft outlived its form"

# Init wizard: a fixture initializer echoes its parameters, so the log shows exactly what would run.
$initializer = Join-Path ([System.IO.Path]::GetTempPath()) ("awz-nav-init-" + [guid]::NewGuid().ToString("N") + ".ps1")
Set-Content -LiteralPath $initializer -Encoding ASCII -Value @'
param([string]$TargetPath, [string]$ProjectName, [string]$Owner, [string]$Mode, [switch]$Force, [switch]$DryRun)
"fixture target=$TargetPath project=$ProjectName owner=$Owner mode=$Mode force=$Force dryrun=$DryRun"
'@
function Show-AwzTuiLog { param($Title, $Subtitle, $Lines, $Step) $script:LogsSeen.Add(($Lines -join "`n")); if ($script:LogInputs.Count) { $script:LogInputs.Dequeue() } else { "__AWZ_EXIT__" } }
function Show-AwzTuiPreview { param($PreviewLines, $Target, $Project, $SelectedMode, $Refresh) if ($script:PreviewInputs.Count) { $script:PreviewInputs.Dequeue() } else { "__AWZ_EXIT__" } }
function Read-Host { param($Prompt) "" }
function Reset-InitFixture {
    Reset-Fixture
    $script:LogsSeen = [System.Collections.Generic.List[string]]::new()
    $script:LogInputs = [System.Collections.Generic.Queue[string]]::new()
    $script:PreviewInputs = [System.Collections.Generic.Queue[string]]::new()
}
try {
    # Existing: preview B returns to the strategy page, strategy back returns to the license, all values kept.
    Reset-InitFixture
    Add-Inputs $script:TextInputs @("E:\fixture\existing", "Existing App", "Owner A", "Owner B")
    Add-Inputs $script:ChoiceInputs @("Refresh", "__AWZ_BACK__", "Preserve")
    Add-Inputs $script:LogInputs @("__AWZ_CONTINUE__", "__AWZ_CONTINUE__", "__AWZ_CONTINUE__")
    Add-Inputs $script:PreviewInputs @("__AWZ_BACK__", "__AWZ_APPLY__")
    Invoke-InitializationWizard -InitializerPath $initializer -InitialMode "Existing"
    Assert-True ($script:TextSeen[1].Value -eq "existing") "Project default did not follow the target directory"
    Assert-True ($script:SelectSeen[1].Selected -eq "Refresh") "Preview back did not return to the strategy page with its choice"
    Assert-True ($script:TextSeen[3].Value -eq "Owner A") "Strategy back did not return to the license with its draft"
    Assert-True ($script:SelectSeen[2].Selected -eq "Refresh" -and $script:LogsSeen.Count -eq 3) "Strategy page lost its choice or the log count changed"
    Assert-True ($script:LogsSeen[2] -match "project=Existing App owner=Owner B mode=Existing force=False dryrun=False") "Apply ran different input than the reviewed form"
    Assert-True (-not $script:AwzSession.FormDrafts.ContainsKey("init")) "Init draft outlived the wizard"

    # High-risk confirmation back returns to the strategy page and never applies.
    Reset-InitFixture
    Add-Inputs $script:TextInputs @("E:\fixture\existing", "Existing App", "Owner A", "__AWZ_BACK__")
    Add-Inputs $script:ChoiceInputs @("Refresh", "Q")
    Add-Inputs $script:LogInputs @("__AWZ_CONTINUE__")
    Add-Inputs $script:PreviewInputs @("__AWZ_APPLY__")
    Invoke-InitializationWizard -InitializerPath $initializer -InitialMode "Existing"
    Assert-True ($script:SelectSeen[1].Selected -eq "Refresh" -and $script:LogsSeen.Count -eq 1 -and $script:LogsSeen[0] -match "force=True dryrun=True") "Confirmation back applied or left the strategy page"

    # New from the home menu: back from the target reaches the mode page with New remembered.
    Reset-InitFixture
    Add-Inputs $script:TextInputs @("__AWZ_BACK__")
    Add-Inputs $script:ChoiceInputs @("Q")
    Invoke-InitializationWizard -InitializerPath $initializer -InitialMode "New"
    Assert-True ($script:SelectSeen.Count -eq 1 -and $script:SelectSeen[0].Selected -eq "New" -and $script:LogsSeen.Count -eq 0) "Back from the target did not reach the remembered mode"
    Assert-True (-not $script:AwzSession.FormDrafts.ContainsKey("init")) "Init draft outlived a cancelled wizard"
}
finally {
    Remove-Item -LiteralPath $initializer -Force -ErrorAction SilentlyContinue
}

Write-Host "AWZ navigation tests passed ($script:checks assertions)"
