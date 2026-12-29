$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'ClaudeSwitcher.ps1'
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($name in @('Get-Setting','Test-Junction','Get-ProfilePath','Get-ProfileLabels','Get-ProfileList','Resolve-ClaudeProfile','Test-ProfileName','Move-LegacyProfileFolder','Get-PackageCachePath')) {
    $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
    if (-not $node) { throw "Missing function: $name" }
    . ([scriptblock]::Create($node.Extent.Text))
}
$prefix = $ast.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:ProfileDirPrefix'}, $true)
if (-not $prefix) { throw 'Missing $script:ProfileDirPrefix' }
$script:ProfileDirPrefix = $prefix.Right.Expression.Value
function Assert($condition, $message) { if (-not $condition) { throw $message } }
# Stands in for WMI: which profile folders a running Claude holds open.
$script:Running = @{}
function Get-RunningProfileMap { return $script:Running }
function Get-LastUsed { param($Path) return $null }
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('claude-layout-test-' + [guid]::NewGuid().ToString('N'))
$originalLocal = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = Join-Path $fixture 'Local'
    $script:ProfileRoot  = Join-Path $env:LOCALAPPDATA 'ClaudeProfiles'
    $script:SettingsPath = Join-Path $script:ProfileRoot 'settings.json'
    $script:DefaultName  = 'Default'
    $cache = Join-Path $env:LOCALAPPDATA 'Packages\TestPackage\LocalCache'
    $script:ClaudeApp = [pscustomobject]@{ Kind = 'Msix'; DefaultProfilePath = (Join-Path $cache 'Roaming\Claude') }
    $script:DefaultProfilePath = $script:ClaudeApp.DefaultProfilePath
    New-Item -ItemType Directory -Path $script:ProfileRoot, (Join-Path $script:ProfileRoot '.switcher') -Force | Out-Null
    $new = { param($id) Join-Path $env:LOCALAPPDATA ($script:ProfileDirPrefix + $id) }
    $old = { param($id) Join-Path $script:ProfileRoot $id }

    # Where a profile lives: directly under %LOCALAPPDATA%, as Cowork's VM needs.
    Assert ((Get-ProfilePath -Id 'Work') -eq (& $new 'Work')) 'New profile not placed directly under LOCALAPPDATA'
    Assert ((Split-Path (Get-ProfilePath -Id 'Work') -Parent) -eq $env:LOCALAPPDATA) 'Profile folder nested'
    Assert ((Get-ProfilePath -Id 'Default') -eq $script:DefaultProfilePath) 'Default moved'
    New-Item -ItemType Directory -Path (& $old 'Busy') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path (& $old 'Busy') 'config.json'), '{}')
    Assert ((Get-ProfilePath -Id 'Busy') -eq (& $old 'Busy')) 'Not-yet-moved profile not found in the old place'
    # An empty leftover at the new place must not win over the real data.
    New-Item -ItemType Directory -Path (Join-Path (& $new 'Busy') 'ChromeNativeHost') -Force | Out-Null
    Assert ((Get-ProfilePath -Id 'Busy') -eq (& $old 'Busy')) 'Empty leftover chosen over the real profile'

    # Listing finds both places, once each, and never the switcher's own folder.
    New-Item -ItemType Directory -Path (& $new 'Work') -Force | Out-Null
    $ids = @(Get-ProfileList -SkipStatus | ForEach-Object { $_.Id })
    Assert (($ids -join ',') -eq 'Default,Busy,Work') "Unexpected profile list: $($ids -join ',')"
    New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'ClaudeProfileSwitcher') -Force | Out-Null
    Assert (@(Get-ProfileList -SkipStatus).Count -eq 3) 'A folder that is not a profile was listed'

    # Add account numbers new accounts after Default, skipping any number in use as a
    # folder or as another account's name. A typed name that matches nothing lists them all.
    foreach ($name in @('Get-NextAccountName', 'Resolve-ProfileOrThrow')) {
        $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
        if (-not $node) { throw "Missing function: $name" }
        . ([scriptblock]::Create($node.Extent.Text))
    }
    Assert ((Get-NextAccountName) -eq 'Account 2') "First new account: $(Get-NextAccountName)"
    New-Item -ItemType Directory -Path (& $new 'Account 2') -Force | Out-Null
    [IO.File]::WriteAllText($script:SettingsPath, '{"Labels":{"Work":"Account 3"}}')
    Assert ((Get-NextAccountName) -eq 'Account 4') "Numbers in use not skipped: $(Get-NextAccountName)"
    Assert ((Resolve-ProfileOrThrow -Name 'Account 3').Id -eq 'Work') 'Account not found by its name'
    $msg = ''
    try { Resolve-ProfileOrThrow -Name 'Nope' | Out-Null } catch { $msg = $_.Exception.Message }
    Assert ($msg -like "*no Claude profile called 'Nope'*Profiles: Default, Account 2, Busy, Account 3") "Unknown name: $msg"
    Remove-Item -LiteralPath (& $new 'Account 2'), $script:SettingsPath -Force

    # Names already taken in either place are refused.
    Assert ((Test-ProfileName -Name 'Work') -like '*already exists*') 'Existing profile name accepted'
    New-Item -ItemType File -Path (& $new 'Taken') -Force | Out-Null
    Assert ((Test-ProfileName -Name 'Taken') -like '*already taken*') 'Name of an existing file accepted'
    Assert ($null -eq (Test-ProfileName -Name 'Fresh')) 'Free name refused'
    Remove-Item -LiteralPath (& $new 'Taken') -Force

    # Names Windows would refuse or quietly change, as a folder or shortcut name.
    $rules = [ordered]@{
        ''              = 'cannot be empty'
        '   '           = 'cannot be empty'
        'a/b'           = 'cannot contain'
        'a:b'           = 'cannot contain'
        "tab`there"     = 'cannot contain'
        '.hidden'       = 'cannot start with a dot'
        'Work.'         = 'end with a dot or space'
        'Work '         = 'end with a dot or space'
        'CON'           = 'reserved name'
        'lpt1.txt'      = 'reserved name'
        ('x' * 41)      = 'too long'
        'add ACCOUNT'   = "switcher's own shortcut"
    }
    foreach ($name in $rules.Keys) {
        $why = Test-ProfileName -Name $name
        Assert ($why -like "*$($rules[$name])*") "Name '$name' gave: $why"
    }
    foreach ($name in 'CONSOLE', 'Work 2', "Caf$([char]0xE9)", ('x' * 40), 'Account.1') {
        Assert ($null -eq (Test-ProfileName -Name $name)) "Valid name '$name' refused: $(Test-ProfileName -Name $name)"
    }
    # Renaming a profile to its own name, or a new case of it, is not a clash with itself.
    Assert ($null -eq (Test-ProfileName -Name 'WORK' -ExceptId 'Work')) 'A profile clashed with its own name'

    # The one-time move.
    New-Item -ItemType Directory -Path (& $old 'Running'), (& $old 'Blocked'), (& $old 'Personal'), (& $old 'Stranded') -Force | Out-Null
    foreach ($id in 'Running', 'Blocked', 'Personal', 'Stranded') { [IO.File]::WriteAllText((Join-Path (& $old $id) 'config.json'), "{""id"":""$id""}") }
    New-Item -ItemType Directory -Path (& $new 'Blocked') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path (& $new 'Blocked') 'keep.txt'), 'someone else''s data')
    $redirectedOld = Join-Path $cache 'Local\ClaudeProfiles\Personal\claude-code-sessions'
    New-Item -ItemType Directory -Path $redirectedOld -Force | Out-Null
    # Store-redirected files under both names: neither side is overwritten, and it is logged.
    New-Item -ItemType Directory -Path (Join-Path $cache 'Local\ClaudeProfiles\Stranded\claude-code-sessions'), (Join-Path $cache 'Local\ClaudeProfile-Stranded') -Force | Out-Null
    $script:Running = @{ (& $old 'Running') = 42 }
    $script:LogPath = Join-Path $fixture 'switcher-error.log'
    Move-LegacyProfileFolder
    $logged = Get-Content -LiteralPath $script:LogPath -Raw -ErrorAction SilentlyContinue
    Assert ($logged -match "Left profile 'Blocked'.*already holds files") 'Skipped move not logged'
    Assert ($logged -notmatch "'Running'") 'Open profile logged as a failure'
    Assert ((Test-Path (Join-Path (& $new 'Personal') 'config.json')) -and (Test-Junction (& $old 'Personal'))) 'Profile not moved, or no junction left at the old place'
    Assert (Test-Path (Join-Path $cache 'Local\ClaudeProfile-Personal\claude-code-sessions')) 'Store-redirected files not moved along'
    Assert ($logged -notmatch "'Personal'") 'Successful move logged'
    Assert (Test-Path (Join-Path (& $new 'Stranded') 'config.json')) 'Profile not moved when its Store-redirected part could not be'
    Assert (Test-Path (Join-Path $cache 'Local\ClaudeProfiles\Stranded\claude-code-sessions')) 'Store-redirected files overwritten or lost'
    Assert ($logged -match "Left part of profile 'Stranded'.*already exists") 'Store-redirected part left behind without a log line'
    Assert (Test-Path (Join-Path (& $old 'Running') 'config.json')) 'Running profile moved'
    Assert ((Test-Path (Join-Path (& $old 'Blocked') 'config.json')) -and (Test-Path (Join-Path (& $new 'Blocked') 'keep.txt'))) 'Non-empty target overwritten'
    Assert ((Test-Path (Join-Path (& $new 'Busy') 'config.json')) -and (Test-Junction (& $old 'Busy'))) 'Empty leftover target not replaced'
    Assert (Test-Path (Join-Path $script:ProfileRoot '.switcher')) 'Switcher folder moved'
    Assert ((Get-ProfilePath -Id 'Running') -eq (& $old 'Running')) 'Running profile not found where it stayed'
    $script:Running = @{}
    Move-LegacyProfileFolder
    Assert ((Test-Path (Join-Path (& $new 'Running') 'config.json')) -and (Test-Junction (& $old 'Running'))) 'Profile not moved once it stopped'

    # The junction keeps old absolute paths resolving, and is never taken for a profile.
    [IO.File]::WriteAllText((Join-Path (& $new 'Personal') 'marker.txt'), 'x')
    Assert (Test-Path (Join-Path (& $old 'Personal') 'marker.txt')) 'Old path does not resolve to the moved profile'
    Assert ((Get-ProfilePath -Id 'Personal') -eq (& $new 'Personal')) 'Junction chosen over the moved profile'
    Assert ((@(Get-ProfileList -SkipStatus | Where-Object { $_.Id -eq 'Personal' })).Count -eq 1) 'Junction listed as a second profile'
    Move-LegacyProfileFolder
    Assert ((Test-Path (Join-Path (& $new 'Personal') 'config.json')) -and (Test-Junction (& $old 'Personal'))) 'Junction treated as a profile to move'

    # Deleting a profile on the Store build also deletes its part in the package's LocalCache.
    $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-ClaudeProfile'}, $true)
    if (-not $node) { throw 'Missing function: Remove-ClaudeProfile' }
    . ([scriptblock]::Create($node.Extent.Text))
    function Remove-ProfileShortcuts { param($Label) }
    function Set-ProfileLabel { param($Id, $Label) }
    function Set-ProfileMapEntry { param($Setting, $Id, $Value) }
    function Sync-Watchdog { }
    $script:IconDir = Join-Path $script:ProfileRoot '.switcher\icons'
    $gone = Join-Path $cache 'Local\ClaudeProfile-Gone'
    $other = Join-Path $cache 'Local\ClaudeProfile-Gone2'
    $legacyPart = Join-Path $cache 'Local\ClaudeProfiles\Gone'
    New-Item -ItemType Directory -Path (& $new 'Gone'), $gone, $other, $legacyPart -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $gone 'config.json'), '{}')
    # Links pointed at another account stay as they are; links pointed at this one are let go,
    # so a later account that reuses the name does not inherit them.
    $script:LinksIn = 'Personal'
    function Get-Setting { param($Name) if ($Name -eq 'OpenLinksIn') { return $script:LinksIn } }
    function Set-Setting { param($Name, $Value) if ($Name -eq 'OpenLinksIn') { $script:LinksIn = $Value } }
    New-Item -ItemType Directory -Path (& $new 'Gone3') -Force | Out-Null
    Remove-ClaudeProfile -Target (Resolve-ClaudeProfile -Name 'Gone3' -SkipStatus)
    Assert ($script:LinksIn -eq 'Personal') 'Deleting an account changed where another account''s links open'
    $script:LinksIn = 'Gone'
    Remove-ClaudeProfile -Target (Resolve-ClaudeProfile -Name 'Gone' -SkipStatus)
    Assert ($null -eq $script:LinksIn) 'Links still point at the deleted account'
    Assert (-not (Test-Path -LiteralPath (& $new 'Gone'))) 'Deleted profile folder still there'
    Assert (-not (Test-Path -LiteralPath $gone)) 'Store-redirected part of a deleted profile left behind'
    Assert (-not (Test-Path -LiteralPath $legacyPart)) 'Store-redirected part left at the old ClaudeProfiles place'
    Assert (Test-Path -LiteralPath $other) 'Another profile''s redirected part deleted'

    Write-Output 'PASS: profiles directly under LOCALAPPDATA, old place still found, empty leftover ignored, listing, taken names, one-time move (junction left at the old place, running, non-empty and empty targets, Store redirect, skipped moves logged).'
} finally {
    $env:LOCALAPPDATA = $originalLocal
    $resolved = [IO.Path]::GetFullPath($fixture)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if (-not $resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected fixture path' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
