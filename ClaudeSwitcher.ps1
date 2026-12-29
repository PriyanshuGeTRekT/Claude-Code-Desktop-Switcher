<#
.SYNOPSIS
    Claude Profile Switcher - run multiple Claude desktop accounts side by side.

.DESCRIPTION
    The Claude desktop app is an Electron app, so it accepts --user-data-dir.
    Each profile directory holds its own cookie jar, Local Storage and config.json,
    which means each one is an independent logged-in account. Instances launched
    against different profile directories run at the same time without conflicting.

    The "Default" profile is your existing install: because Claude ships as an MSIX
    (Store) package, its real data lives inside the package container. Default is
    launched through the shell app model so it keeps full package identity
    (protocol handlers, native messaging host, auto-update).

.PARAMETER Launch
    Launch the named profile, or bring its window forward if it is already running,
    then exit without showing the switcher. Used by shortcuts.

.PARAMETER List
    Print profiles and their running state to the console, then exit.

.PARAMETER Shortcut
    Create desktop and Start menu shortcuts for the named profile, then exit.

.PARAMETER To
    Directory to write the -Shortcut shortcut into instead of the desktop and Start menu.

.PARAMETER Install
    Copy the switcher to a fixed location under %LOCALAPPDATA%\ClaudeProfiles and put a
    "Claude Profile Switcher" shortcut on the desktop and in the Start menu, and a
    "Claude - Add account" shortcut in the Start menu. Then opens the switcher.

.PARAMETER ClaudePath
    Full path to Claude.exe, for installs this script cannot find on its own.
    The choice is remembered, so it only needs to be given once.

.PARAMETER Tray
    Start in the notification area without opening the window. Used by "Start with Windows".

.PARAMETER AddAccount
    Create a new profile and open Claude at its sign-in screen. Used by the
    "Claude - Add account" Start menu shortcut.

.PARAMETER RouteSignIns
    Turn on sign-in routing: make the switcher the handler for claude:// links, so a
    browser sign-in comes back to the account that asked for it instead of Default.

.PARAMETER Status
    Print the state of sign-in routing, where other claude:// links open, which accounts
    are kept running, and each open account, then exit.

.PARAMETER Revert
    Turn sign-in routing off and put the original claude:// handler back.

.PARAMETER HandleLink
    Used by Windows once sign-in routing is on: the claude:// link to forward. Not meant
    to be typed, and refused when combined with any other parameter.

.PARAMETER OpenLink
    Open a claude:// link in a chosen account (-Account), or in the account OpenLinksIn
    names, or in Default.

.PARAMETER Account
    The account -OpenLink opens the link in.

.PARAMETER OpenLinksIn
    Remember an account for claude:// links that are not sign-ins, once sign-in routing
    brings them to the switcher. "Default" forgets it again.

.PARAMETER Close
    Close the named account's Claude, then exit.

.PARAMETER Restart
    Close the named account's Claude if it is open, then open it again. The way to pick
    up changed launch flags or environment variables.

.PARAMETER Version
    Print the switcher's version, then exit.

.PARAMETER Update
    Install the latest release over the installed copy (this script itself when there is
    none), if it is newer, then exit.

.PARAMETER CheckUpdate
    Used by the window once a day: look for a newer release and note it for the window
    to show, then exit. Downloads the release's checksum file, and the script only when
    the checksum differs.

.PARAMETER KeepRunning
    Keep the named account open: reopen it when a Claude update, a logoff or a restart
    closed it. Closing it yourself leaves it closed. Creates the watchdog task.

.PARAMETER StopKeeping
    Stop keeping the named account open. Removes the watchdog task once no account is kept.

.PARAMETER Watch
    One pass of the watchdog, as the scheduled task runs it every two minutes.

.PARAMETER InstallWatchdog
    Create (or refresh) the per-user scheduled task that runs -Watch.

.PARAMETER RemoveWatchdog
    Delete that task. The kept-running choices stay in settings.json.

.PARAMETER ShortcutStyle
    How shortcuts (and the taskbar, claude:// and watchdog launchers) start the switcher:
    headless (default), hidden, or plain. For antivirus products that delete the default
    shape. Remakes every shortcut.

.PARAMETER Uninstall
    Remove everything the switcher put outside its profiles: shortcuts, the watchdog task,
    sign-in routing, the installed copy. Accounts stay signed in in their folders.

.PARAMETER RemoveProfiles
    With -Uninstall: delete the extra accounts' folders too, which signs them out here,
    and the settings.

.PARAMETER Doctor
    Print what a bug report needs: versions, where Claude is, each account's state, the
    routing, update and watchdog state, and the last lines of each log. Your Windows user
    name is replaced with <user>.

.EXAMPLE
    .\ClaudeSwitcher.ps1
    .\ClaudeSwitcher.ps1 -Launch Work
    .\ClaudeSwitcher.ps1 -Shortcut Work
    .\ClaudeSwitcher.ps1 -AddAccount
    .\ClaudeSwitcher.ps1 -RouteSignIns
    .\ClaudeSwitcher.ps1 -OpenLink "claude://claude.ai/new" -Account Work
    .\ClaudeSwitcher.ps1 -Restart Work
#>

# Note for anyone editing this: PowerShell variable names are case-insensitive and
# parameters live in script scope, so a script-scope variable sharing a parameter's
# name silently reassigns that parameter and fails its type constraint. Keep internal
# state named well away from anything in this param block.
[CmdletBinding()]
param(
    [string]$Launch,
    [switch]$List,
    [string]$Shortcut,
    [string]$To,
    [switch]$Install,
    [string]$ClaudePath,
    [switch]$Tray,
    [switch]$AddAccount,
    [switch]$RouteSignIns,
    [switch]$Status,
    [switch]$Revert,
    [string]$HandleLink,
    [string]$OpenLink,
    [string]$Account,
    [string]$OpenLinksIn,
    [string]$Close,
    [string]$Restart,
    [switch]$Version,
    [switch]$Update,
    [switch]$CheckUpdate,
    [string]$KeepRunning,
    [string]$StopKeeping,
    [switch]$Watch,
    [switch]$InstallWatchdog,
    [switch]$RemoveWatchdog,
    [string]$ShortcutStyle,
    [switch]$Uninstall,
    [switch]$RemoveProfiles,
    [switch]$Doctor
)

$ErrorActionPreference = 'Stop'

# When launched from a shortcut there is no console to print to, so anything fatal
# goes to a log file and a message box.
$script:LogPath = Join-Path $env:LOCALAPPDATA 'ClaudeProfiles\switcher-error.log'

trap {
    $detail = "[{0}] {1}`r`n{2}`r`n{3}`r`n" -f (Get-Date -Format 's'), $_.Exception.Message, $_.InvocationInfo.PositionMessage, $_.ScriptStackTrace
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:LogPath -Parent) | Out-Null
        Add-Content -LiteralPath $script:LogPath -Value $detail
    } catch { }
    # -Launch never loads WinForms, but a shortcut-launched failure with no message box
    # looks exactly like nothing happening, so load it just to report the error.
    try { Add-Type -AssemblyName System.Windows.Forms } catch { }
    if ('System.Windows.Forms.MessageBox' -as [type]) {
        [System.Windows.Forms.MessageBox]::Show(
            "$($_.Exception.Message)`r`n`r`nDetails written to:`r`n$($script:LogPath)",
            'Claude Profile Switcher', 'OK', 'Error') | Out-Null
    }
    Write-Error $detail -ErrorAction Continue
    exit 1
}

# ---------------------------------------------------------------- discovery --

# Everything we create lives here, well clear of anything Claude owns. The switcher's
# own files sit in a dot-folder so they can never be mistaken for a profile.
$script:ProfileRoot     = Join-Path $env:LOCALAPPDATA 'ClaudeProfiles'
# Extra profiles' data lives directly under %LOCALAPPDATA%, never nested: see Get-ProfilePath.
$script:ProfileDirPrefix = 'ClaudeProfile-'
$script:SwitcherHome    = Join-Path $script:ProfileRoot '.switcher'
$script:IconDir         = Join-Path $script:SwitcherHome 'icons'
$script:InstalledScript = Join-Path $script:SwitcherHome 'ClaudeSwitcher.ps1'
$script:SettingsPath    = Join-Path $script:ProfileRoot 'settings.json'
$script:DefaultName     = 'Default'
$script:ScriptPath      = $MyInvocation.MyCommand.Path
# Bumped with each release (see CONTRIBUTING). Not named $script:Version: that would
# silently overwrite the -Version switch, the case-insensitive trap from CONTRIBUTING.
$script:SwitcherVersion = '2.4.3'
$script:RouterLogPath   = Join-Path $script:SwitcherHome 'sign-in-router.log'

<#
    .SYNOPSIS
        Checks that -HandleLink was not combined with any other parameter.
    .PARAMETER Bound
        The script's $PSBoundParameters.
    .OUTPUTS
        [bool] $true when -HandleLink is absent or is the only parameter bound.
#>
function Test-HandleLinkAlone {
    # -HandleLink carries a link from the browser, and Windows hands a quote inside it to
    # this script as separate arguments, so a crafted link can bring parameters of its own.
    # With -HandleLink, nothing else may be bound.
    param([Collections.IDictionary]$Bound)
    return ($Bound.Keys -notcontains 'HandleLink') -or ($Bound.Count -eq 1)
}

# Checked before any parameter is acted on: -ClaudePath, for one, is saved to settings.json
# further down, and every later run would launch it. Write-RouterLog is not defined yet,
# hence the direct write.
if (-not (Test-HandleLinkAlone -Bound $PSBoundParameters)) {
    try {
        New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
        Add-Content -LiteralPath $script:RouterLogPath -Value ('[{0}] Refused: -HandleLink arrived together with other parameters.' -f (Get-Date -Format 's'))
    } catch { }
    return
}

<#
    .SYNOPSIS
        Reads one top-level value from settings.json.
    .DESCRIPTION
        Returns $null when the file is missing, cannot be parsed, or has no such key.
    .PARAMETER Name
        The top-level property to read.
    .OUTPUTS
        The value as ConvertFrom-Json produced it (string, number, bool, array or
        PSCustomObject), or $null.
#>
function Get-Setting {
    param([Parameter(Mandatory)][string]$Name)
    if (-not (Test-Path -LiteralPath $script:SettingsPath)) { return $null }
    try { return (Get-Content -LiteralPath $script:SettingsPath -Raw | ConvertFrom-Json).$Name } catch { return $null }
}

<#
    .SYNOPSIS
        Writes one top-level value to settings.json, keeping the others.
    .DESCRIPTION
        Reads the existing file into a hashtable (an unreadable file counts as empty), sets
        the key, creates %LOCALAPPDATA%\ClaudeProfiles if needed and rewrites the whole file
        as UTF-8 JSON (depth 4). A $null value is stored as null, not removed.
    .PARAMETER Name
        The top-level property to write.
    .PARAMETER Value
        The value to store; anything ConvertTo-Json can write.
#>
function Set-Setting {
    param([Parameter(Mandatory)][string]$Name, $Value)
    $bag = @{}
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            (Get-Content -LiteralPath $script:SettingsPath -Raw | ConvertFrom-Json).PSObject.Properties |
                ForEach-Object { $bag[$_.Name] = $_.Value }
        } catch { }
    }
    $bag[$Name] = $Value
    New-Item -ItemType Directory -Force -Path $script:ProfileRoot | Out-Null
    ($bag | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
}

<#
    .SYNOPSIS
        Builds the object that describes one Claude install.
    .PARAMETER Kind
        'Msix' for the Store build, 'Classic' for the installer build ('not found' when
        -Doctor runs without one).
    .PARAMETER Exe
        Full path to Claude.exe.
    .PARAMETER Version
        The Store package version, or 'unknown'.
    .PARAMETER AppUserModelId
        The Store app's AppUserModelID (<package family>!Claude); $null for the installer
        build.
    .PARAMETER DefaultProfilePath
        The data folder Claude was installed with, for the original account.
    .OUTPUTS
        [pscustomobject] with Kind, Exe, Version, AppUserModelId and DefaultProfilePath.
#>
function New-InstallInfo {
    param([string]$Kind, [string]$Exe, [string]$Version, [string]$AppUserModelId, [string]$DefaultProfilePath)
    return [pscustomobject]@{
        Kind               = $Kind
        Exe                = $Exe
        Version            = $Version
        AppUserModelId     = $AppUserModelId
        DefaultProfilePath = $DefaultProfilePath
    }
}

<#
    Claude ships in two shapes on Windows and they keep their data in different places:

      Store / MSIX  - the package container redirects %APPDATA%\Claude to
                      %LOCALAPPDATA%\Packages\<family>\LocalCache\Roaming\Claude
      Installer     - a plain Electron app using %APPDATA%\Claude directly

    The install path contains the version number and therefore changes each time the
    app updates itself, so a found path is only ever trusted while it still exists.

    Those are the folders Claude was installed with. Newer builds (seen on Store 6.28899)
    move the data out of them, see Resolve-ClaudeDataPath, so DefaultProfilePath here is
    only where the data started; $script:DefaultProfilePath is where it is now. The Store
    package's LocalCache is still found from the former (Get-PackageCachePath).
#>
function Find-ClaudeInstall {
    # Store build.
    $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pkg -and $pkg.InstallLocation) {
        $exe = Join-Path $pkg.InstallLocation 'app\Claude.exe'
        if (-not (Test-Path -LiteralPath $exe)) {
            $exe = Get-ChildItem -LiteralPath $pkg.InstallLocation -Filter 'Claude.exe' -Recurse -ErrorAction SilentlyContinue |
                   Select-Object -First 1 -ExpandProperty FullName
        }
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            return New-InstallInfo 'Msix' $exe ([string]$pkg.Version) "$($pkg.PackageFamilyName)!Claude" `
                (Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache\Roaming\Claude")
        }
    }

    # Installer build: registry entries first, then the usual locations.
    $dirs = New-Object System.Collections.Generic.List[string]
    foreach ($root in @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        Get-ItemProperty $root -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like '*Claude*' -and $_.InstallLocation } |
            ForEach-Object { $dirs.Add($_.InstallLocation) }
    }
    $dirs.Add((Join-Path $env:LOCALAPPDATA 'AnthropicClaude'))
    $dirs.Add((Join-Path $env:LOCALAPPDATA 'Programs\Claude'))
    $dirs.Add((Join-Path $env:ProgramFiles 'Claude'))
    if (${env:ProgramFiles(x86)}) { $dirs.Add((Join-Path ${env:ProgramFiles(x86)} 'Claude')) }

    foreach ($dir in $dirs) {
        if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { continue }
        $exe = Join-Path $dir 'Claude.exe'
        if (-not (Test-Path -LiteralPath $exe)) {
            # Squirrel-style installs park the current build in a versioned app-* folder.
            $exe = Get-ChildItem -LiteralPath $dir -Filter 'Claude.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                   Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
        }
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            return New-InstallInfo 'Classic' $exe 'unknown' $null (Join-Path $env:APPDATA 'Claude')
        }
    }

    throw "Could not find the Claude desktop app on this computer.`r`n`r`nIf it is installed somewhere unusual, point at it once and the choice is remembered:`r`n    .\ClaudeSwitcher.ps1 -ClaudePath `"C:\path\to\Claude.exe`""
}

<#
    .SYNOPSIS
        Decides which Claude install to use.
    .DESCRIPTION
        Tried in order: the path given on this run (an error when the file does not exist),
        the ClaudePath saved in settings.json, the InstallCache setting (only with
        -AllowCache, and only while its exe still exists), then a fresh Find-ClaudeInstall,
        whose result is saved as the new InstallCache. A given or saved path is always
        treated as an installer ('Classic') build with its data in %APPDATA%\Claude.
    .PARAMETER Override
        A path to Claude.exe given on the command line; empty to skip.
    .PARAMETER AllowCache
        Accept the result of an earlier search. Used by -Launch and the link handlers, which
        run on every click.
    .OUTPUTS
        An install object from New-InstallInfo. Throws when Override does not exist or when
        no install is found.
#>
function Resolve-ClaudeInstall {
    param([string]$Override, [switch]$AllowCache)

    # 1. A path given on this run. A typo here used to be silently ignored, which only
    # hid the problem, so it is an error now.
    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        if (-not (Test-Path -LiteralPath $Override -PathType Leaf)) {
            throw "-ClaudePath points at '$Override', which does not exist."
        }
        $full = (Resolve-Path -LiteralPath $Override).ProviderPath
        return New-InstallInfo 'Classic' $full 'unknown' $null (Join-Path $env:APPDATA 'Claude')
    }

    # 2. A path given on a previous run.
    $saved = Get-Setting 'ClaudePath'
    if ($saved -and (Test-Path -LiteralPath $saved -PathType Leaf)) {
        return New-InstallInfo 'Classic' $saved 'unknown' $null (Join-Path $env:APPDATA 'Claude')
    }

    # 3. The last search result. Get-AppxPackage alone costs a noticeable fraction of a
    # second and shortcuts pay it on every click. Only -Launch uses this: an update makes
    # the versioned path vanish and we fall through, and the window and tray always do a
    # fresh search, which keeps the cache from pointing at a superseded build for long.
    if ($AllowCache) {
        $cached = Get-Setting 'InstallCache'
        if ($cached -and $cached.Exe -and (Test-Path -LiteralPath $cached.Exe -PathType Leaf)) {
            return New-InstallInfo $cached.Kind $cached.Exe $cached.Version $cached.AppUserModelId $cached.DefaultProfilePath
        }
    }

    $found = Find-ClaudeInstall
    try { Set-Setting 'InstallCache' $found } catch { }
    return $found
}

<#
    Newer Claude builds keep their data in %LOCALAPPDATA%\Claude-Data\<name> and run with it
    as --user-data-dir. The folder they were installed with (the Store package's
    LocalCache\Roaming\Claude, or %APPDATA%\Claude) then holds only a marker file named
    .user-data-left.<name>, so reading Default's chats, sign-in state or last use there
    finds nothing: Transfer chats said Default had no chats, and refused it as a target.
    Seen on Store 6.28899 as .user-data-left.claude_<publisher id>, next to a README.txt
    in Claude-Data that tells people not to move anything in it.

    Returns where the data in $Path lives now, or $Path when it has not moved. A marker is
    followed only to a folder Claude has written its config.json in. Without a marker
    (cleaned up by hand, say) and without a config.json of its own, a Store build's folder
    is tried under its package family name, which is the name observed.
#>
$script:DataLeftMarker = '.user-data-left.'

<#
    .SYNOPSIS
        Follows a .user-data-left marker to where a Claude data folder has moved.
    .DESCRIPTION
        See the note above $script:DataLeftMarker. Candidate names come from
        .user-data-left.<name> files in Path, newest first, plus the lower-cased package
        family name from AppUserModelId when Path has no config.json. The first
        %LOCALAPPDATA%\Claude-Data\<name> holding a config.json wins. Names that are not
        plain folder names are skipped.
    .PARAMETER Path
        The data folder Claude was installed with.
    .PARAMETER AppUserModelId
        The Store app's AppUserModelID, if any.
    .OUTPUTS
        [string] the folder the data is in now, or Path unchanged (also when Path is empty).
#>
function Resolve-ClaudeDataPath {
    param([string]$Path, [string]$AppUserModelId)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    # -Filter alone would also match a bare ".user-data-left": Windows wildcards let ".*" match nothing.
    $names = @(Get-ChildItem -LiteralPath $Path -Force -File -Filter "$($script:DataLeftMarker)*" -ErrorAction SilentlyContinue |
               Where-Object { $_.Name.Length -gt $script:DataLeftMarker.Length -and $_.Name.StartsWith($script:DataLeftMarker, [StringComparison]::OrdinalIgnoreCase) } |
               Sort-Object LastWriteTime -Descending | ForEach-Object { $_.Name.Substring($script:DataLeftMarker.Length) })
    if (-not (Test-Path -LiteralPath (Join-Path $Path 'config.json')) -and $AppUserModelId -match '^([^!]+)!') {
        $names += $Matches[1].ToLowerInvariant()
    }
    foreach ($name in $names) {
        # A marker's name becomes part of a path: a plain folder name only, never .. or a separator.
        if ($name -notmatch '^[A-Za-z0-9_-][A-Za-z0-9._-]*$') { continue }
        $moved = Join-Path (Join-Path $env:LOCALAPPDATA 'Claude-Data') $name
        if (Test-Path -LiteralPath (Join-Path $moved 'config.json') -PathType Leaf) { return $moved }
    }
    return $Path
}

# The Store package's LocalCache, which receives the package's redirected writes to
# %LOCALAPPDATA% (see Get-CodeSessionRoot). Anchored on the folder Claude was installed
# with, which keeps that shape even after the data itself has moved to Claude-Data.

<#
    .SYNOPSIS
        Returns the Store package's LocalCache folder.
    .DESCRIPTION
        Two levels up from $script:ClaudeApp.DefaultProfilePath (LocalCache\Roaming\Claude),
        so it stays right after the data itself moves to Claude-Data. Only meaningful for
        the Store build.
    .OUTPUTS
        [string] the LocalCache path.
#>
function Get-PackageCachePath {
    return (Split-Path (Split-Path $script:ClaudeApp.DefaultProfilePath -Parent) -Parent)
}

<#
    .SYNOPSIS
        Resolves the Claude install and refreshes the script-scope variables that describe
        it.
    .DESCRIPTION
        Sets $script:ClaudeApp, $script:ClaudeExe and $script:DefaultProfilePath (through
        Resolve-ClaudeDataPath). The script's -ClaudePath parameter is passed as the
        override.
    .PARAMETER AllowCache
        Passed on to Resolve-ClaudeInstall.
#>
function Update-ClaudeInstall {
    param([switch]$AllowCache)
    $script:ClaudeApp          = Resolve-ClaudeInstall -Override $ClaudePath -AllowCache:$AllowCache
    $script:ClaudeExe          = $script:ClaudeApp.Exe
    $script:DefaultProfilePath = Resolve-ClaudeDataPath -Path $script:ClaudeApp.DefaultProfilePath -AppUserModelId $script:ClaudeApp.AppUserModelId
}

# Answered before looking for Claude, so it works on a machine without it.
if ($Version) { $script:SwitcherVersion; return }

# ------------------------------------------------------------------ updates --

<#
    Releases publish ClaudeSwitcher.ps1 next to SHA256SUMS.txt. A check fetches the
    checksum file (about 300 bytes) and compares it with the installed copy; the script
    itself is fetched only when they differ, and installed only when it matches the
    checksum, parses, and is newer. Nothing else is sent or fetched, and nothing at all
    once "UpdateCheck": false is in settings.json.
#>
$script:ReleaseBase    = 'https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/latest/download'
$script:UpdateInfoPath = Join-Path $script:SwitcherHome 'update-available.json'
$script:UpdateLogPath  = Join-Path $script:SwitcherHome 'update.log'

<#
    .SYNOPSIS
        Appends a timestamped line to update.log.
    .DESCRIPTION
        The log is deleted and started over once it passes 100 KB. Any failure is ignored.
    .PARAMETER Message
        The text to log.
#>
function Write-UpdateLog {
    param([string]$Message)
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:UpdateLogPath -Parent) | Out-Null
        if ((Test-Path -LiteralPath $script:UpdateLogPath) -and (Get-Item -LiteralPath $script:UpdateLogPath).Length -gt 100KB) {
            Remove-Item -LiteralPath $script:UpdateLogPath -Force
        }
        Add-Content -LiteralPath $script:UpdateLogPath -Value ('[{0}] {1}' -f (Get-Date -Format 's'), $Message)
    } catch { }
}

# The sha256sum line for one file name in a SHA256SUMS.txt, with or without the binary
# marker (*) in front of the name.

<#
    .SYNOPSIS
        Finds one file's SHA-256 in the text of a SHA256SUMS.txt.
    .DESCRIPTION
        Reads sha256sum-style lines, with or without the '*' binary marker before the file
        name.
    .PARAMETER Sums
        The checksum file's contents.
    .PARAMETER File
        The file name to look up; matched exactly.
    .OUTPUTS
        [string] the hash in lower case, or $null when the file is not listed.
#>
function Get-PublishedHash {
    param([string]$Sums, [Parameter(Mandatory)][string]$File)
    foreach ($line in @($Sums -split "`r?`n")) {
        if ($line -match '^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -eq $File) { return $Matches[1].ToLower() }
    }
    return $null
}

<#
    .SYNOPSIS
        Reads the $script:SwitcherVersion value out of a copy of this script's text.
    .PARAMETER Text
        The full script text.
    .OUTPUTS
        [string] the version, or $null when there is no version line (releases before
        2.3.0).
#>
function Get-ScriptVersion {
    param([string]$Text)
    if ($Text -match "(?m)^\`$script:SwitcherVersion\s*=\s*'([^']+)'") { return $Matches[1] }
    return $null
}

# -1, 0 or 1 for A against B, on the dotted numbers; anything after them (a pre-release
# tag) is ignored, and missing parts count as 0.

<#
    .SYNOPSIS
        Compares two dotted version strings.
    .DESCRIPTION
        Only the leading digits and dots count: anything from the first other character on
        (a pre-release tag) is ignored, and missing parts count as 0.
    .PARAMETER A
        The first version.
    .PARAMETER B
        The version to compare it with.
    .OUTPUTS
        [int] -1 when A is older than B, 0 when they are equal, 1 when A is newer.
#>
function Compare-SwitcherVersion {
    param([Parameter(Mandatory)][string]$A, [Parameter(Mandatory)][string]$B)
    $pa = @(($A -replace '[^0-9.].*$', '') -split '\.' | Where-Object { $_ -ne '' } | ForEach-Object { [int]$_ })
    $pb = @(($B -replace '[^0-9.].*$', '') -split '\.' | Where-Object { $_ -ne '' } | ForEach-Object { [int]$_ })
    for ($i = 0; $i -lt [math]::Max($pa.Count, $pb.Count); $i++) {
        $x = $(if ($i -lt $pa.Count) { $pa[$i] } else { 0 })
        $y = $(if ($i -lt $pb.Count) { $pb[$i] } else { 0 })
        if ($x -ne $y) { return $(if ($x -lt $y) { -1 } else { 1 }) }
    }
    return 0
}

# The file an update replaces: the installed copy when there is one, else this script.
function Get-UpdateTarget {
    if (Test-Path -LiteralPath $script:InstalledScript) { return $script:InstalledScript }
    return $script:ScriptPath
}

# The version of the file an update would replace, which is not always the running one:
# a copy run from a download or the repo updates the installed copy. A file from before
# the version line (2.3.0) counts as 0, so anything versioned is newer than it.
function Get-UpdateTargetVersion {
    $target = Get-UpdateTarget
    if ($target -eq $script:ScriptPath) { return $script:SwitcherVersion }
    if (-not (Test-Path -LiteralPath $target)) { return '0' }
    $found = Get-ScriptVersion -Text (Get-Content -LiteralPath $target -Raw)
    if ($found) { return $found }
    return '0'
}

function Get-WebFile {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Path)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $previous = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try { Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Path -TimeoutSec 30 } finally { $ProgressPreference = $previous }
}

# A downloaded script is accepted only when it matches the published checksum and parses.
# Returns its version, or $null for a release older than the version line itself (before
# 2.3.0), which can never be newer.
function Test-DownloadedScript {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedHash)
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $ExpectedHash.ToLower()) { throw "The downloaded script does not match the published checksum." }
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count) { throw "The downloaded script does not parse: $($errors[0].Message)" }
    return (Get-ScriptVersion -Text (Get-Content -LiteralPath $Path -Raw))
}

function New-TempFileName {
    param([string]$Suffix)
    return (Join-Path ([IO.Path]::GetTempPath()) ('claude-switcher-' + [guid]::NewGuid().ToString('N') + $Suffix))
}

# Looks at the latest release. Returns @{ Version; Path } for a newer script, downloaded
# and verified into a temporary file, or $null when the installed one is current.

<#
    .SYNOPSIS
        Checks the latest GitHub release for a newer copy of the switcher.
    .DESCRIPTION
        Fetches SHA256SUMS.txt first; when the update target already has the published hash,
        nothing else is fetched. Otherwise the script is downloaded to a temp file and
        checked with Test-DownloadedScript, and kept only when its version is newer than the
        update target's. Throws when the release lists no checksum for ClaudeSwitcher.ps1,
        on a download error, or when the check fails.
    .OUTPUTS
        A hashtable with Version and Path (the checked temp file), or $null when there is
        nothing newer.
#>
function Find-SwitcherUpdate {
    $sumsPath = New-TempFileName -Suffix '.txt'
    try {
        Get-WebFile -Url "$($script:ReleaseBase)/SHA256SUMS.txt" -Path $sumsPath
        $published = Get-PublishedHash -Sums (Get-Content -LiteralPath $sumsPath -Raw) -File 'ClaudeSwitcher.ps1'
    } finally { Remove-Item -LiteralPath $sumsPath -Force -ErrorAction SilentlyContinue }
    if (-not $published) { throw 'The release has no checksum for ClaudeSwitcher.ps1.' }
    $target = Get-UpdateTarget
    if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLower() -eq $published) { return $null }
    $scriptPath = New-TempFileName -Suffix '.ps1'
    try {
        # Inside the try: a download that fails halfway leaves a partial file behind too.
        Get-WebFile -Url "$($script:ReleaseBase)/ClaudeSwitcher.ps1" -Path $scriptPath
        $found = Test-DownloadedScript -Path $scriptPath -ExpectedHash $published
    } catch {
        Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
        throw
    }
    if (-not $found -or (Compare-SwitcherVersion -A $found -B (Get-UpdateTargetVersion)) -le 0) {
        # A different file that is not newer: a release from before the version line, a
        # development build here, or a re-published release. Not an update.
        Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
        return $null
    }
    return @{ Version = $found; Path = $scriptPath }
}

<#
    .SYNOPSIS
        Puts a downloaded update in place of the update target.
    .DESCRIPTION
        Copies the file over Get-UpdateTarget, unblocks it, deletes the temp file and
        update-available.json, and writes a line to update.log.
    .PARAMETER Found
        The result of Find-SwitcherUpdate.
#>
function Install-SwitcherUpdate {
    param([Parameter(Mandatory)]$Found)
    $target = Get-UpdateTarget
    # Read before the copy: afterwards the installed copy already carries the new version.
    $previous = Get-UpdateTargetVersion
    Copy-Item -LiteralPath $Found.Path -Destination $target -Force
    try { Unblock-File -LiteralPath $target } catch { }
    Remove-Item -LiteralPath $Found.Path -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $script:UpdateInfoPath -Force -ErrorAction SilentlyContinue
    Write-UpdateLog "Installed $($Found.Version) over $previous at $target."
}

<#
    .SYNOPSIS
        Tells whether a switcher window or tray is running in this session.
    .DESCRIPTION
        Checks for the Local\ClaudeProfileSwitcher mutex that the window holds.
    .OUTPUTS
        [bool]
#>
function Test-SwitcherRunning {
    $existing = $null
    return [System.Threading.Mutex]::TryOpenExisting('Local\ClaudeProfileSwitcher', [ref]$existing)
}

# The daily look, run by the window in a process of its own so a slow connection never
# freezes it. Leaves update-available.json for the window to read, or removes it.
if ($CheckUpdate) {
    try {
        $found = Find-SwitcherUpdate
        if ($found) {
            Remove-Item -LiteralPath $found.Path -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
            @{ Version = $found.Version; Checked = (Get-Date).ToString('o') } | ConvertTo-Json | Set-Content -LiteralPath $script:UpdateInfoPath -Encoding UTF8
            Write-UpdateLog "Found $($found.Version) (installed: $($script:SwitcherVersion))."
        } else {
            Remove-Item -LiteralPath $script:UpdateInfoPath -Force -ErrorAction SilentlyContinue
        }
    } catch { Write-UpdateLog "Check failed: $($_.Exception.Message)" }
    return
}

if ($Update) {
    # Reported on the console, not through the window's error box.
    try {
        $found = Find-SwitcherUpdate
        if (-not $found) { "You have the latest version ($($script:SwitcherVersion))."; return }
        Install-SwitcherUpdate -Found $found
        "Installed $($found.Version) to $(Get-UpdateTarget)."
        if (Test-SwitcherRunning) { 'The switcher window or tray is open: exit it and open it again to use the new version.' }
    } catch {
        Write-UpdateLog "Update failed: $($_.Exception.Message)"
        Write-Error "Could not update: $($_.Exception.Message)" -ErrorAction Continue
        exit 1
    }
    return
}

$script:ResolveError = $null
try {
    Update-ClaudeInstall -AllowCache:([bool]$Launch -or [bool]$HandleLink -or [bool]$OpenLink)
} catch {
    # -Doctor is for exactly this situation too, so it carries on with what it has.
    if (-not $Doctor) { throw }
    $script:ResolveError      = $_.Exception.Message
    $script:ClaudeApp          = New-InstallInfo 'not found' '' 'unknown' $null (Join-Path $env:APPDATA 'Claude')
    $script:ClaudeExe          = ''
    $script:DefaultProfilePath = Resolve-ClaudeDataPath -Path $script:ClaudeApp.DefaultProfilePath
}
# Not after a -Doctor run that could not use the path: that would replace a working saved
# path with an empty one.
if ($ClaudePath -and -not $script:ResolveError) { Set-Setting 'ClaudePath' $script:ClaudeApp.Exe }

# ------------------------------------------------------------------- native --

# Compiling this costs a moment, so it only happens on paths that need it.

<#
    .SYNOPSIS
        Loads System.Drawing and compiles the Native.WinApi P/Invoke class.
    .DESCRIPTION
        Safe to call repeatedly: the class is compiled only the first time in a process.
#>
function Initialize-Native {
    Add-Type -AssemblyName System.Drawing
    if ('Native.WinApi' -as [type]) { return }
    Add-Type -Name WinApi -Namespace Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")]   public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern bool IsIconic(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern bool AllowSetForegroundWindow(int dwProcessId);
[DllImport("user32.dll")]   public static extern bool DestroyIcon(IntPtr hIcon);
[DllImport("user32.dll")]   public static extern bool SetProcessDPIAware();
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern uint PrivateExtractIcons(string file, int index, int cx, int cy, IntPtr[] icons, uint[] ids, uint count, uint flags);
[DllImport("user32.dll")]   public static extern IntPtr GetTopWindow(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);
[DllImport("user32.dll")]   public static extern bool IsWindowVisible(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern int GetWindowTextLength(IntPtr hWnd);
[DllImport("user32.dll")]   public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
[DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
public static extern int AssocQueryString(int flags, int str, string assoc, string extra, System.Text.StringBuilder result, ref uint size);
'@
}

# ----------------------------------------------------------------- profiles --

# The junction left at a moved profile's old place (see Move-LegacyProfileFolder).

<#
    .SYNOPSIS
        Tells whether a path is a reparse point, such as the junction left at a moved
        profile's old place.
    .PARAMETER Path
        The path to check.
    .OUTPUTS
        [bool] $false also when the path does not exist.
#>
function Test-Junction {
    param([Parameter(Mandatory)][string]$Path)
    $i = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    return [bool]($i -and ($i.Attributes -band [IO.FileAttributes]::ReparsePoint))
}

<#
    .SYNOPSIS
        Returns the data folder for a profile id.
    .DESCRIPTION
        Default maps to $script:DefaultProfilePath. Any other id maps to
        %LOCALAPPDATA%\ClaudeProfile-<id>, except that the old ClaudeProfiles\<id> folder is
        used while it exists, is not a junction, and the new place has no config.json (the
        profile has not been moved yet). Nothing is created.
    .PARAMETER Id
        The profile id (its folder name), not its display name.
    .OUTPUTS
        [string] the folder path.
#>
function Get-ProfilePath {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq $script:DefaultName) { return $script:DefaultProfilePath }
    # Directly under %LOCALAPPDATA%: Cowork's VM service is told only the data folder's
    # name and looks for its Linux image in %LOCALAPPDATA%\<name>, so in a nested folder
    # the VM never starts ("VHDX file not found"). A junction there is refused.
    $path   = Join-Path $env:LOCALAPPDATA ($script:ProfileDirPrefix + $Id)
    $legacy = Join-Path $script:ProfileRoot $Id
    # Not moved yet (it was running, see Move-LegacyProfileFolder): keep using the old
    # folder rather than start an empty profile. Also when only an empty leftover sits
    # at the new place, which a half-finished manual move can leave behind.
    if ((Test-Path -LiteralPath $legacy) -and -not (Test-Junction $legacy) -and -not (Test-Path -LiteralPath (Join-Path $path 'config.json'))) { return $legacy }
    return $path
}

# Matches the desktop app's own executable, whichever version of it is running.

<#
    .SYNOPSIS
        Builds a regex matching the desktop app's Claude.exe path, whichever version is
        running.
    .DESCRIPTION
        For the Store build it matches any version of the same package under WindowsApps, so
        an instance still on the previous build counts. For the installer build it matches
        the folder holding Claude.exe, or the one above it when that is a versioned app-*
        folder. This is what tells the desktop app apart from the Claude Code CLI, which is
        also called claude.exe.
    .OUTPUTS
        [string] a regex anchored at the start of the path.
#>
function Get-DesktopExePattern {
    $dir = Split-Path $script:ClaudeExe -Parent
    if ($script:ClaudeApp.Kind -eq 'Msix') {
        # ...\WindowsApps\Claude_1.2.3.0_x64__<publisher>\app\Claude.exe. Any version is
        # accepted so an instance still on the previous build after an update is not missed.
        $pkgDir = Split-Path $dir -Parent
        if ((Split-Path $pkgDir -Leaf) -match '^([^_]+)_.*__(.+)$') {
            return '^' + [regex]::Escape((Split-Path $pkgDir -Parent)) + '\\' +
                   [regex]::Escape($Matches[1]) + '_[^\\]*__' + [regex]::Escape($Matches[2]) + '\\'
        }
    }
    if ((Split-Path $dir -Leaf) -like 'app-*') { $dir = Split-Path $dir -Parent }
    return '^' + [regex]::Escape($dir) + '\\'
}

<#
    .SYNOPSIS
        Finds the running desktop Claude main processes and the profile folder each one
        uses.
    .DESCRIPTION
        Asks WMI for Claude.exe processes, keeps those without a --type= switch whose path
        matches Get-DesktopExePattern, and reads --user-data-dir from the command line. A
        process without one counts as Default. When two processes report the same folder,
        the first one found is kept.
    .OUTPUTS
        [hashtable] of profile folder (no trailing backslash) to process id.
#>
function Get-RunningProfileMap {
    # Maps a profile directory to the PID of the top-level Claude window process.
    # Child processes carry --type=renderer and friends, so they are filtered out. The
    # path check matters just as much: the Claude Code CLI is also called claude.exe,
    # the desktop app runs one per Code session, and WMI matches names case-insensitively.
    $map     = @{}
    $pattern = Get-DesktopExePattern
    $procs = Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandLine -and $_.CommandLine -notmatch '--type=' -and
                            $_.ExecutablePath -and $_.ExecutablePath -match $pattern }

    foreach ($p in $procs) {
        # Quoted paths may contain spaces (C:\Users\John Doe\...), unquoted ones cannot.
        if ($p.CommandLine -match '--user-data-dir=(?:"([^"]+)"|(\S+))') {
            $key = $(if ($Matches[1]) { $Matches[1] } else { $Matches[2] }).TrimEnd('\')
        } else {
            $key = $script:DefaultProfilePath.TrimEnd('\')
        }
        if (-not $map.ContainsKey($key)) { $map[$key] = $p.ProcessId }
    }
    return $map
}

# Display names. A profile's folder name is its permanent id: Electron keeps absolute
# paths inside its data, so renaming the folder could break the profile, and existing
# shortcuts refer to profiles by folder name. Renaming only ever changes this label.

<#
    .SYNOPSIS
        Reads the display names given to profiles.
    .DESCRIPTION
        The Labels setting maps a profile's id (its folder name, which never changes) to the
        name shown for it.
    .OUTPUTS
        [hashtable] of profile id to label; empty when none are set.
#>
function Get-ProfileLabels {
    $map = @{}
    $raw = Get-Setting 'Labels'
    if ($raw) { $raw.PSObject.Properties | ForEach-Object { $map[$_.Name] = [string]$_.Value } }
    return $map
}

<#
    .SYNOPSIS
        Sets or clears a profile's display name.
    .DESCRIPTION
        An empty label, or one exactly equal to the id (case-sensitive), removes the entry,
        so the id is shown again.
    .PARAMETER Id
        The profile id.
    .PARAMETER Label
        The new display name; empty to clear it.
#>
function Set-ProfileLabel {
    param([Parameter(Mandatory)][string]$Id, [string]$Label)
    $map = Get-ProfileLabels
    if ([string]::IsNullOrWhiteSpace($Label) -or $Label -ceq $Id) { $map.Remove($Id) } else { $map[$Id] = $Label }
    Set-Setting 'Labels' $map
}

<#
    .SYNOPSIS
        Estimates when Claude last used a profile folder.
    .DESCRIPTION
        Looks at the write times of Preferences, Local State, config.json, window-state.json
        and Network\Cookies, which Electron and Claude rewrite while running.
    .PARAMETER Path
        The profile folder.
    .OUTPUTS
        [datetime] the newest of those times, or $null when none of the files exist (never
        run).
#>
function Get-LastUsed {
    param([Parameter(Mandatory)][string]$Path)
    # A directory's own timestamp only moves when direct children are added or removed,
    # so look at files Electron and Claude rewrite while running.
    $stamps = foreach ($f in 'Preferences', 'Local State', 'config.json', 'window-state.json', 'Network\Cookies') {
        $full = Join-Path $Path $f
        if (Test-Path -LiteralPath $full) { (Get-Item -LiteralPath $full -Force).LastWriteTime }
    }
    # None of those files means Claude has never run against this profile.
    return ($stamps | Sort-Object -Descending | Select-Object -First 1)
}

<#
    .SYNOPSIS
        Lists every profile, Default first.
    .DESCRIPTION
        Other profiles come from the ClaudeProfile-* folders under %LOCALAPPDATA% and, from
        the old layout, folders under ClaudeProfiles that are neither dot-folders nor
        junctions. They follow Default sorted by id, each listed once.
    .PARAMETER SkipStatus
        Skip the WMI process lookup and the last-used scan, which is much faster. Pid and
        LastUsed are then $null.
    .OUTPUTS
        A list of [pscustomobject] with Id, Name (label or id), Path, IsDefault, Pid and
        LastUsed.
#>
function Get-ProfileList {
    param([switch]$SkipStatus)
    $running = $(if ($SkipStatus) { @{} } else { Get-RunningProfileMap })
    $labels  = Get-ProfileLabels
    $result  = New-Object System.Collections.Generic.List[object]

    $ids = New-Object System.Collections.Generic.List[string]
    $ids.Add($script:DefaultName)
    $found = @(Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Directory -Filter "$($script:ProfileDirPrefix)*" -ErrorAction SilentlyContinue |
               ForEach-Object { $_.Name.Substring($script:ProfileDirPrefix.Length) })
    # Plus any still in the old place, because they were running when the move was tried.
    if (Test-Path -LiteralPath $script:ProfileRoot) {
        $found += @(Get-ChildItem -LiteralPath $script:ProfileRoot -Directory -ErrorAction SilentlyContinue |
                    Where-Object { -not $_.Name.StartsWith('.') -and -not (Test-Junction $_.FullName) } | ForEach-Object { $_.Name })
    }
    $found | Where-Object { $_ -and $_ -ne $script:DefaultName } | Sort-Object -Unique | ForEach-Object { $ids.Add($_) }

    foreach ($id in $ids) {
        $path = Get-ProfilePath -Id $id
        $result.Add([pscustomobject]@{
            Id        = $id
            Name      = $(if ($labels[$id]) { $labels[$id] } else { $id })
            Path      = $path
            IsDefault = ($id -eq $script:DefaultName)
            Pid       = $running[$path.TrimEnd('\')]
            LastUsed  = $(if ($SkipStatus) { $null } else { Get-LastUsed -Path $path })
        })
    }
    return $result
}

<#
    .SYNOPSIS
        Finds a profile by id, or failing that by display name.
    .PARAMETER Name
        An id or display name; compared with -eq, so case does not matter.
    .PARAMETER SkipStatus
        Passed on to Get-ProfileList.
    .OUTPUTS
        The profile object, or $null when nothing matches.
#>
function Resolve-ClaudeProfile {
    param([Parameter(Mandatory)][string]$Name, [switch]$SkipStatus)
    $all = Get-ProfileList -SkipStatus:$SkipStatus
    $hit = $all | Where-Object { $_.Id -eq $Name } | Select-Object -First 1
    if (-not $hit) { $hit = $all | Where-Object { $_.Name -eq $Name } | Select-Object -First 1 }
    return $hit
}

<#
    .SYNOPSIS
        Checks whether a name can be used for a profile.
    .DESCRIPTION
        Refuses an empty name, characters Windows forbids in file names, a leading dot, a
        trailing dot or space, reserved device names, more than 40 characters, 'Add
        account', and any id or display name already in use. For a new profile it also
        refuses a name whose folder already exists in either layout.
    .PARAMETER Name
        The proposed name.
    .PARAMETER ExceptId
        The id of a profile being renamed: its own current name is then not counted as
        taken, and the folder check is skipped.
    .OUTPUTS
        [string] the reason the name is refused, or $null when it can be used.
#>
function Test-ProfileName {
    param([string]$Name, [string]$ExceptId)
    if ([string]::IsNullOrWhiteSpace($Name))              { return 'Name cannot be empty.' }
    if ($Name -match '[\\/:*?"<>|\x00-\x1f]')             { return 'Name cannot contain \ / : * ? " < > |' }
    # Windows silently strips a trailing dot or space, so "Work." would quietly become "Work".
    if ($Name -match '^\.|[. ]$')                         { return 'Name cannot start with a dot or end with a dot or space.' }
    if ($Name -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { return "'$Name' is a reserved name on Windows." }
    if ($Name.Length -gt 40)                              { return 'Name is too long (40 characters max).' }
    if ($Name -eq 'Add account')                          { return "'Add account' is the name of the switcher's own shortcut." }
    foreach ($p in (Get-ProfileList -SkipStatus)) {
        if ($p.Id -eq $ExceptId) { continue }
        if ($p.Id -eq $Name -or $p.Name -eq $Name)        { return "A profile named '$Name' already exists." }
    }
    if (-not $ExceptId) {
        foreach ($taken in (Join-Path $env:LOCALAPPDATA ($script:ProfileDirPrefix + $Name)), (Join-Path $script:ProfileRoot $Name)) {
            if (Test-Path -LiteralPath $taken) { return "'$Name' is already taken by $taken." }
        }
    }
    return $null
}

<#
    .SYNOPSIS
        Creates the folder for a new profile.
    .DESCRIPTION
        The name is not checked here; callers run Test-ProfileName first.
    .PARAMETER Name
        Used as the new profile id.
    .OUTPUTS
        The new profile object.
#>
function New-ClaudeProfile {
    param([Parameter(Mandatory)][string]$Name)
    $path = Get-ProfilePath -Id $Name
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    return (Resolve-ClaudeProfile -Name $Name -SkipStatus)
}

<#
    .SYNOPSIS
        Returns the first free 'Account <n>' name, counting from 2.
    .OUTPUTS
        [string]
#>
function Get-NextAccountName {
    # New accounts are created before anyone knows which login will go in them, so they
    # start out numbered after Default and can be renamed once signed in.
    for ($n = 2; ; $n++) {
        if (-not (Test-ProfileName -Name "Account $n")) { return "Account $n" }
    }
}

<#
    .SYNOPSIS
        Creates the next numbered profile and opens Claude in it.
    .DESCRIPTION
        The profile is empty, so Claude starts at its sign-in screen. Start-ClaudeProfile
        leaves the started process in $script:LaunchedProcess.
    .OUTPUTS
        The new profile object.
#>
function Add-ClaudeAccount {
    $created = New-ClaudeProfile -Name (Get-NextAccountName)
    # Straight to the sign-in screen: there is nothing else to do with an empty profile.
    Start-ClaudeProfile -Id $created.Id | Out-Null
    return $created
}

<#
    .SYNOPSIS
        Brings a Claude process's main window to the front.
    .DESCRIPTION
        Restores the window first when it is minimized.
    .PARAMETER ProcessId
        The Claude main process.
    .OUTPUTS
        [bool] $false when the process is gone or has no main window (hidden to the tray,
        for one); otherwise $true.
#>
function Show-ProfileWindow {
    param([Parameter(Mandatory)][int]$ProcessId)
    $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (-not $proc -or $proc.MainWindowHandle -eq [IntPtr]::Zero) { return $false }
    Initialize-Native
    $handle = $proc.MainWindowHandle
    if ([Native.WinApi]::IsIconic($handle)) { [Native.WinApi]::ShowWindow($handle, 9) | Out-Null }   # SW_RESTORE
    [Native.WinApi]::SetForegroundWindow($handle) | Out-Null
    return $true
}

# Runs $Action with the profile's ProfileEnv variables set in this process, so the Claude
# it starts inherits them, then puts the previous values back (or removes them), so a
# later launch of another profile from this process does not get them too.

<#
    .SYNOPSIS
        Runs a script block with a profile's environment variables set in this process.
    .DESCRIPTION
        The variables come from the ProfileEnv setting; names that are not valid identifiers
        are skipped. Afterwards each variable gets its previous value back, or is removed if
        it was not set before.
    .PARAMETER Id
        The profile id.
    .PARAMETER Action
        The script block to run, typically one that starts Claude.
    .OUTPUTS
        Whatever Action returns.
#>
function Invoke-WithProfileEnv {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][scriptblock]$Action)
    $saved = @{}
    $vars  = (Get-Setting 'ProfileEnv').$Id
    if ($vars) {
        foreach ($p in $vars.PSObject.Properties) {
            if ($p.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$' -or $saved.ContainsKey($p.Name)) { continue }
            $saved[$p.Name] = [Environment]::GetEnvironmentVariable($p.Name, 'Process')
            [Environment]::SetEnvironmentVariable($p.Name, [string]$p.Value, 'Process')
        }
    }
    try { & $Action }
    finally {
        foreach ($n in $saved.Keys) {
            # A PowerShell $null reaches .NET as an empty string, which PowerShell 7 keeps as
            # an empty variable instead of removing it. A real null removes it on both.
            $previous = $(if ($null -eq $saved[$n]) { [NullString]::Value } else { $saved[$n] })
            [Environment]::SetEnvironmentVariable($n, $previous, 'Process')
        }
    }
}

# "NAME=value" lines, as typed in the Edit dialog, to the map ProfileEnv stores. Lines
# that are blank or start with # are skipped; the rest must have a valid name before the
# first = and are reported back, not silently dropped.

<#
    .SYNOPSIS
        Parses the NAME=value lines typed in the Edit dialog.
    .DESCRIPTION
        Lines are trimmed; blank lines and lines starting with # are skipped. The name is
        the text before the first = and must be a letter or _ followed by letters, digits or
        _; the value is the rest of the line. A later line with the same name wins.
    .PARAMETER Text
        The text box contents.
    .OUTPUTS
        [pscustomobject] with Vars (an ordered dictionary of name to value) and Invalid (the
        lines that were refused).
#>
function ConvertFrom-EnvLines {
    param([string]$Text)
    $vars = [ordered]@{}
    $invalid = @()
    foreach ($line in @($Text -split "`r?`n")) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $i = $l.IndexOf('=')
        $name = $(if ($i -gt 0) { $l.Substring(0, $i).Trim() } else { '' })
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { $invalid += $l; continue }
        $vars[$name] = $l.Substring($i + 1)
    }
    return [pscustomobject]@{ Vars = $vars; Invalid = $invalid }
}

<#
    .SYNOPSIS
        Turns a stored ProfileEnv map back into NAME=value lines.
    .PARAMETER Vars
        A dictionary, or a PSCustomObject as read from settings.json.
    .OUTPUTS
        [string] the lines joined with CRLF; empty when Vars is empty or $null.
#>
function ConvertTo-EnvLines {
    param($Vars)
    if (-not $Vars) { return '' }
    $pairs = $(if ($Vars -is [System.Collections.IDictionary]) { $Vars.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" } }
               else { $Vars.PSObject.Properties | ForEach-Object { "$($_.Name)=$($_.Value)" } })
    return (@($pairs) -join "`r`n")
}

# Extra command line flags for one account, from settings.json:
#   "ProfileArgs": { "<profile id>": "--flag --other=1" }
#   "ProfileArgs": { "<profile id>": ["--flag", "a value with spaces"] }
# A string is used as typed; array items are quoted when they need it. They go on every
# launch of that account, so shortcuts pick them up without being made again. A line
# break cannot be part of a command line, so it becomes a space.

<#
    .SYNOPSIS
        Returns a profile's extra command line flags from the ProfileArgs setting.
    .DESCRIPTION
        A string is used as typed. Array items are joined with spaces, and an item
        containing whitespace or a quote is quoted, with inner quotes escaped. Line breaks
        become spaces.
    .PARAMETER Id
        The profile id.
    .OUTPUTS
        [string] the flags; empty when none are set.
#>
function Get-ProfileArgs {
    param([Parameter(Mandatory)][string]$Id)
    $raw = (Get-Setting 'ProfileArgs').$Id
    if ($null -eq $raw) { return '' }
    $items = @(if ($raw -is [string]) { $raw } else {
        # Windows' quoting rules: backslashes are doubled where a quote follows them, the
        # closing one included, so "C:\My dir\" does not swallow its own closing quote.
        # \z, not $: in .NET $ also matches before a final line break, which becomes a space
        # below, so the backslashes there do not stand before the closing quote.
        foreach ($i in $raw) { $v = [string]$i; if ($v -match '[\s"]') { '"' + (($v -replace '(\\*)"', '$1$1\"') -replace '(\\+)\z', '$1$1') + '"' } else { $v } }
    })
    return (($items -join ' ') -replace '[\r\n]+', ' ').Trim()
}

# The command line for one launch of an account: its folder, its extra flags, then the
# link, if any. Default on the Store build never comes here: it starts through the shell,
# which takes no flags.

<#
    .SYNOPSIS
        Builds the Claude.exe command line for one launch of a profile.
    .DESCRIPTION
        In order: --user-data-dir with the folder (when Path is given), the profile's extra
        flags, then the quoted link.
    .PARAMETER Id
        The profile id, used to look up its extra flags.
    .PARAMETER Path
        The profile folder; leave empty for Default, which uses Claude's own folder.
    .PARAMETER Link
        A claude:// link to pass on, already accepted by Test-SafeLink.
    .OUTPUTS
        [string] the arguments.
#>
function Get-LaunchArgLine {
    param([Parameter(Mandatory)][string]$Id, [string]$Path, [string]$Link)
    $parts = New-Object System.Collections.Generic.List[string]
    if ($Path) { $parts.Add("--user-data-dir=`"$Path`"") }
    $extra = Get-ProfileArgs -Id $Id
    if ($extra) { $parts.Add($extra) }
    if ($Link) { $parts.Add("`"$Link`"") }
    return ($parts -join ' ')
}

# Windows' own way to start a packaged (Store) app with a command line. It gives the new
# process the package identity, as starting it from the Start menu does.
$script:PackagedActivationSource = @'
using System;
using System.Runtime.InteropServices;
namespace ClaudeSwitcherNative {
    [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager {
        [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
            [MarshalAs(UnmanagedType.LPWStr)] string arguments, int options, out uint processId);
    }
    [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
    class ApplicationActivationManager { }
    public static class PackagedApp {
        // AO_NOERRORUI: report a failure to the caller instead of showing Windows' own dialog.
        public static uint Activate(string appUserModelId, string arguments) {
            var manager = (IApplicationActivationManager)new ApplicationActivationManager();
            uint pid;
            int hr = manager.ActivateApplication(appUserModelId, arguments, 0x2, out pid);
            if (hr < 0) { Marshal.ThrowExceptionForHR(hr); }
            return pid;
        }
    }
}
'@

<#
    .SYNOPSIS
        Starts a Store app through Windows' IApplicationActivationManager.
    .DESCRIPTION
        Compiles the small COM wrapper on first use. Windows' own error dialog is
        suppressed, so a failure throws instead.
    .PARAMETER AppUserModelId
        The app's AppUserModelID.
    .PARAMETER Arguments
        The command line passed to the app.
    .OUTPUTS
        [int] the process id of the started app.
#>
function Invoke-PackagedActivation {
    param([Parameter(Mandatory)][string]$AppUserModelId, [string]$Arguments)
    if (-not ('ClaudeSwitcherNative.PackagedApp' -as [type])) { Add-Type -TypeDefinition $script:PackagedActivationSource }
    return [int][ClaudeSwitcherNative.PackagedApp]::Activate($AppUserModelId, $Arguments)
}

<#
    Starts Claude.exe with this command line for one account and returns the process.

    On the Store build, Windows can refuse to run Claude.exe straight from its protected
    install folder: "This command cannot be run due to the error: Access is denied."
    It was reported on Windows 10 IoT LTSC after Claude was reinstalled (issue #28), while
    the original account, which already starts through the shell, kept working. Claude is
    then started through Windows' activation for packaged apps, which passes the same
    command line. That route cannot carry the account's own environment variables,
    because the new process is started by Windows rather than by the switcher, so it is
    only a fallback, and the log says so when variables were set.
#>
function Start-ClaudeProcess {
    param([Parameter(Mandatory)][string]$Id, [string]$ArgLine, [string]$WindowStyle = 'Normal')
    $launch = @{ FilePath = $script:ClaudeExe; WindowStyle = $WindowStyle; PassThru = $true; ErrorAction = 'Stop' }
    if ($ArgLine) { $launch.ArgumentList = $ArgLine }
    try {
        return (Invoke-WithProfileEnv -Id $Id { Start-Process @launch })
    } catch {
        $direct = $_
        if ($script:ClaudeApp.Kind -ne 'Msix' -or -not $script:ClaudeApp.AppUserModelId) { throw }
        try {
            $processId = Invoke-PackagedActivation -AppUserModelId $script:ClaudeApp.AppUserModelId -Arguments $ArgLine
        } catch {
            throw "Could not start Claude for '$Id'.`r`n`r`nStarting Claude.exe directly failed: $($direct.Exception.Message)`r`nStarting it as a Store app failed too: $($_.Exception.Message)"
        }
        $note = "Started '$Id' through Windows' app activation, because starting Claude.exe directly failed: $($direct.Exception.Message)"
        $vars = (Get-Setting 'ProfileEnv').$Id
        if ($vars -and @($vars.PSObject.Properties).Count) { $note += " Its environment variables could not be passed this way." }
        try { Add-Content -LiteralPath $script:LogPath -Value ('[{0}] {1}' -f (Get-Date -Format 's'), $note) } catch { }
        $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
        # Activation has no "start minimized". The watchdog reopens accounts minimized so
        # they never jump in front of what you are doing, so do it as the window appears.
        if ($WindowStyle -eq 'Minimized' -and $process) { Set-ProcessWindowMinimized -Process $process }
        return $process
    }
}

# Minimizes a new process's main window as soon as it has one, without activating it.

<#
    .SYNOPSIS
        Minimizes a new process's main window, without activating it, as soon as it appears.
    .DESCRIPTION
        Polls every 100 ms until the window exists, the process exits or the time runs out.
        Errors are ignored.
    .PARAMETER Process
        The [System.Diagnostics.Process] to watch.
    .PARAMETER TimeoutSeconds
        How long to wait for the window. Default 20.
#>
function Set-ProcessWindowMinimized {
    param([Parameter(Mandatory)]$Process, [int]$TimeoutSeconds = 20)
    try {
        Initialize-Native
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ((Get-Date) -lt $deadline -and -not $Process.HasExited) {
            $Process.Refresh()
            if ($Process.MainWindowHandle -ne [IntPtr]::Zero) {
                [Native.WinApi]::ShowWindow($Process.MainWindowHandle, 7) | Out-Null   # SW_SHOWMINNOACTIVE
                return
            }
            Start-Sleep -Milliseconds 100
        }
    } catch { }
}

# Returns 'focused' when the profile was already open, 'started' otherwise.

<#
    .SYNOPSIS
        Opens a profile's Claude, or brings its window forward when it is already open.
    .DESCRIPTION
        A running profile with a main window is focused. Otherwise Default starts through
        shell:AppsFolder on the Store build (keeping package identity) or as Claude.exe with
        its flags on the installer build. Any other profile gets its folder created if
        needed, sign-in routing prepared when it is on, a Start menu shortcut if it has none
        (the taskbar takes its icon from there), and Claude.exe started with
        --user-data-dir; that process is kept in $script:LaunchedProcess, and
        $script:ShortcutJustCreated says whether a shortcut was made. A profile hidden to
        the tray is launched again, which Electron hands to the running copy. The install is
        resolved again when Claude.exe has gone after an update.
    .PARAMETER Id
        The profile id.
    .PARAMETER Minimized
        Ask for a minimized window. Best effort: Electron may ignore it.
    .OUTPUTS
        'focused' when the profile was already running, 'started' otherwise.
#>
function Start-ClaudeProfile {
    param([Parameter(Mandatory)][string]$Id, [switch]$Minimized)

    $path = Get-ProfilePath -Id $Id
    $open = (Get-RunningProfileMap)[$path.TrimEnd('\')]
    # A window hidden to the tray has no main window handle. Launching again is still
    # right then: Electron's single instance lock hands it to the running copy.
    if ($open -and (Show-ProfileWindow -ProcessId $open)) { return 'focused' }

    # The tray can outlive a Claude update, which removes the versioned exe under us.
    if (-not (Test-Path -LiteralPath $script:ClaudeExe)) { Update-ClaudeInstall }

    if ($Id -eq $script:DefaultName) {
        if ($script:ClaudeApp.Kind -eq 'Msix') {
            # Through the shell app model, so the instance keeps package identity.
            Start-Process 'explorer.exe' -ArgumentList "shell:AppsFolder\$($script:ClaudeApp.AppUserModelId)"
        } else {
            $launch = @{ FilePath = $script:ClaudeExe; WindowStyle = 'Normal' }
            $argLine = Get-LaunchArgLine -Id $Id
            if ($argLine) { $launch.ArgumentList = $argLine }
            Invoke-WithProfileEnv -Id $Id { Start-Process @launch }
        }
        return $(if ($open) { 'focused' } else { 'started' })
    }

    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    if (Test-SignInRoutingOn) {
        try { Update-SignInRouting -Id $Id } catch { Write-RouterLog "Could not prepare sign-in routing: $($_.Exception.Message)" }
    }
    # The taskbar takes a custom group's icon from the Start menu shortcut carrying the
    # same identity, and shows Claude's plain icon without one. Made before Claude starts,
    # so it is there when the button is created. Cosmetic, so a failure is ignored.
    $startMenu = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'
    $target = Resolve-ClaudeProfile -Name $Id -SkipStatus
    $script:ShortcutJustCreated = $false
    if ($target -and -not (Test-Path -LiteralPath (Join-Path $startMenu "Claude - $($target.Name).lnk"))) {
        try { New-ProfileShortcut -Target $target -Directory $startMenu | Out-Null; $script:ShortcutJustCreated = $true } catch { }
    }
    # -WindowStyle Normal matters: shortcuts run us without a window, and without an
    # explicit show state Claude would inherit ours and start with an invisible window.
    # The process is kept so its window can be given the profile's taskbar identity.
    $argLine = Get-LaunchArgLine -Id $Id -Path $path
    # Minimized is best effort: it goes in STARTUPINFO, which Electron may or may not honour.
    $show = $(if ($Minimized) { 'Minimized' } else { 'Normal' })
    $script:LaunchedProcess = Start-ClaudeProcess -Id $Id -ArgLine $argLine -WindowStyle $show
    return $(if ($open) { 'focused' } else { 'started' })
}

# The main process and every Claude.exe that descends from it (renderers, GPU, the
# crash handler), found through parent ids.

<#
    .SYNOPSIS
        Lists a Claude main process and every Claude.exe descended from it.
    .DESCRIPTION
        Walks parent process ids in a single WMI snapshot of the Claude.exe processes.
    .PARAMETER MainProcessId
        The main process.
    .OUTPUTS
        [int[]] process ids, the main one first.
#>
function Get-ClaudeProcessFamily {
    param([Parameter(Mandatory)][int]$MainProcessId)
    $all = @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" -ErrorAction SilentlyContinue |
             Select-Object ProcessId, ParentProcessId)
    $family = New-Object System.Collections.Generic.List[int]
    $family.Add($MainProcessId)
    $queue = @($MainProcessId)
    while ($queue.Count) {
        $next = @()
        foreach ($parent in $queue) {
            foreach ($p in $all) {
                if ([int]$p.ParentProcessId -eq $parent -and -not $family.Contains([int]$p.ProcessId)) {
                    $family.Add([int]$p.ProcessId)
                    $next += [int]$p.ProcessId
                }
            }
        }
        $queue = $next
    }
    return $family.ToArray()
}

# Closes the main window politely, waits up to GraceSeconds for the process to leave on
# its own, then ends it and whatever of its family is still there, and waits for them to
# go. Returns the ids still running after that, which is empty unless Windows refused
# (an elevated Claude, for one). Pure process work, so the tests can run it on a stand-in.

<#
    .SYNOPSIS
        Ends a group of processes, giving the main one a chance to close first.
    .DESCRIPTION
        Asks the main process to close its main window and waits up to GraceSeconds for it
        to exit, then force-stops every id in ProcessIds and waits up to 5 seconds for them
        to go.
    .PARAMETER ProcessIds
        All the ids to end, the main one included.
    .PARAMETER MainProcessId
        The process whose window is closed politely first.
    .PARAMETER GraceSeconds
        How long to wait after the polite close. Default 3.
    .OUTPUTS
        [int[]] the ids still running afterwards; empty when all ended.
#>
function Stop-ProcessGroup {
    param([Parameter(Mandatory)][int[]]$ProcessIds, [Parameter(Mandatory)][int]$MainProcessId, [int]$GraceSeconds = 3)
    $main = Get-Process -Id $MainProcessId -ErrorAction SilentlyContinue
    if ($main) {
        try { if ($main.MainWindowHandle -ne [IntPtr]::Zero) { $main.CloseMainWindow() | Out-Null } } catch { }
        try { $main.WaitForExit($GraceSeconds * 1000) | Out-Null } catch { }
    }
    foreach ($id in $ProcessIds) {
        try { Stop-Process -Id $id -Force -ErrorAction Stop } catch { }
    }
    $until = (Get-Date).AddSeconds(5)
    $left  = @($ProcessIds)
    while ($left.Count -and (Get-Date) -lt $until) {
        $left = @($ProcessIds | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        if ($left.Count) { Start-Sleep -Milliseconds 200 }
    }
    return $left
}

# Ends one account's Claude. Returns 'closed', or 'not running'. Asked to close its
# window, Claude only hides it to the tray, so after a polite close and a moment to flush
# the process is ended, and its children follow it.

<#
    .SYNOPSIS
        Closes one profile's Claude and ends its process family.
    .DESCRIPTION
        Throws when Windows will not end the main process (Claude running as administrator,
        for one), because the profile's single-instance lock would stay held.
    .PARAMETER Id
        The profile id.
    .PARAMETER GraceSeconds
        Passed on to Stop-ProcessGroup. Default 3.
    .OUTPUTS
        'closed', or 'not running' when the profile was not open.
#>
function Stop-ClaudeProfile {
    param([Parameter(Mandatory)][string]$Id, [int]$GraceSeconds = 3)
    $path = Get-ProfilePath -Id $Id
    $main = (Get-RunningProfileMap)[$path.TrimEnd('\')]
    if (-not $main) { return 'not running' }
    $left = @(Stop-ProcessGroup -ProcessIds (Get-ClaudeProcessFamily -MainProcessId $main) -MainProcessId $main -GraceSeconds $GraceSeconds)
    # The main process is what holds the account's single-instance lock. While it lives,
    # a restart would only hand the launch back to it, so this is a failure, not 'closed'.
    if ($left -contains $main) {
        $who = $(try { (Resolve-ClaudeProfile -Name $Id -SkipStatus).Name } catch { $Id })
        throw "Windows would not let the switcher end '$who' (process $main). It may be running as administrator; close it from its own window or tray icon."
    }
    return 'closed'
}

# -------------------------------------------------------------------- icons --

# Shortcuts used to point their icon at Claude.exe itself. On the Store build that path
# contains the version, so every update left them blank. These copies never move.

$script:Palette = @(
    @(66, 133, 180), @(76, 150, 96), @(150, 96, 180), @(190, 80, 110),
    @(60, 150, 150), @(90, 110, 200), @(200, 150, 50), @(80, 86, 100))

<#
    .SYNOPSIS
        Returns one badge colour from the palette.
    .PARAMETER Index
        Palette index; it wraps around past the end.
    .OUTPUTS
        [System.Drawing.Color]
#>
function Get-PaletteColor {
    param([Parameter(Mandatory)][int]$Index)
    $rgb = $script:Palette[$Index % $script:Palette.Count]
    return [System.Drawing.Color]::FromArgb($rgb[0], $rgb[1], $rgb[2])
}

# One setting's map of profile id to value, as a hashtable. Used for Colors, ChosenColors,
# ProfileEnv and ProfileArgs, which all have that shape.

<#
    .SYNOPSIS
        Reads a per-profile setting as a hashtable of profile id to value.
    .DESCRIPTION
        For settings shaped as { "<profile id>": value }: Colors, ChosenColors, ProfileEnv,
        ProfileArgs and KeepRunning.
    .PARAMETER Setting
        Name of the setting in settings.json.
    .OUTPUTS
        [hashtable] keyed by profile id; empty when the setting is absent.
#>
function Get-ProfileMap {
    param([Parameter(Mandatory)][string]$Setting)
    $map = @{}
    $raw = Get-Setting $Setting
    if ($raw) { $raw.PSObject.Properties | ForEach-Object { $map[$_.Name] = $_.Value } }
    return $map
}

<#
    .SYNOPSIS
        Sets or removes one profile's entry in a per-profile setting.
    .DESCRIPTION
        A $null value removes the entry. The whole map is written back with Set-Setting.
    .PARAMETER Setting
        Name of the setting in settings.json.
    .PARAMETER Id
        The profile id the entry belongs to.
    .PARAMETER Value
        The value to store, or $null to remove the entry.
#>
function Set-ProfileMapEntry {
    param([Parameter(Mandatory)][string]$Setting, [Parameter(Mandatory)][string]$Id, $Value)
    $map = Get-ProfileMap -Setting $Setting
    if ($null -eq $Value) { $map.Remove($Id) } else { $map[$Id] = $Value }
    Set-Setting $Setting $map
}

# A colour the user picked in Edit, if any; otherwise -1. Kept apart from the automatic
# assignment so an upgrade changes nobody's icon file names or taskbar identities.

<#
    .SYNOPSIS
        Returns the colour the user picked for a profile in the Edit dialog.
    .PARAMETER Id
        The profile id.
    .OUTPUTS
        [int] a palette index, or -1 when none was picked.
#>
function Get-ProfileChosenColor {
    param([Parameter(Mandatory)][string]$Id)
    $chosen = Get-ProfileMap -Setting 'ChosenColors'
    if ($chosen.ContainsKey($Id)) { return ([int]$chosen[$Id] % $script:Palette.Count) }
    return -1
}

<#
    .SYNOPSIS
        Saves the colour picked for a profile in the ChosenColors setting.
    .PARAMETER Id
        The profile id.
    .PARAMETER Index
        Palette index; stored modulo the palette size.
#>
function Set-ProfileChosenColor {
    param([Parameter(Mandatory)][string]$Id, [int]$Index)
    Set-ProfileMapEntry -Setting 'ChosenColors' -Id $Id -Value ($Index % $script:Palette.Count)
}

<#
    .SYNOPSIS
        Returns a profile's badge colour as a palette index.
    .DESCRIPTION
        A picked colour wins. Otherwise the automatic colour from the Colors setting is
        used; a profile without one is given the colour fewest existing profiles have (the
        lowest index on a tie), and that is saved.
    .PARAMETER Id
        The profile id.
    .OUTPUTS
        [int] a palette index.
#>
function Get-ProfileColorIndex {
    param([Parameter(Mandatory)][string]$Id)
    $picked = Get-ProfileChosenColor -Id $Id
    if ($picked -ge 0) { return $picked }
    # Assigned once and remembered: a hash of the name would regularly give two profiles
    # the same colour, and a colour that changes later would defeat the point.
    $assigned = @{}
    foreach ($e in (Get-ProfileMap -Setting 'Colors').GetEnumerator()) { $assigned[$e.Key] = [int]$e.Value }
    if (-not $assigned.ContainsKey($Id)) {
        $alive = @(Get-ProfileList -SkipStatus | ForEach-Object { $_.Id })
        $use = New-Object int[] $script:Palette.Count
        # The colour each other profile shows: one picked in Edit counts instead of its assigned one.
        $chosen = Get-ProfileMap -Setting 'ChosenColors'
        foreach ($k in $alive) {
            if ($chosen.ContainsKey($k)) { $use[[int]$chosen[$k] % $script:Palette.Count]++ }
            elseif ($assigned.ContainsKey($k)) { $use[$assigned[$k] % $script:Palette.Count]++ }
        }
        $pick = 0
        for ($i = 1; $i -lt $script:Palette.Count; $i++) { if ($use[$i] -lt $use[$pick]) { $pick = $i } }
        $assigned[$Id] = $pick
        Set-Setting 'Colors' $assigned
    }
    return ($assigned[$Id] % $script:Palette.Count)
}

<#
    .SYNOPSIS
        Returns a profile's badge colour.
    .PARAMETER Id
        The profile id.
    .OUTPUTS
        [System.Drawing.Color]
#>
function Get-ProfileColor {
    param([Parameter(Mandatory)][string]$Id)
    return (Get-PaletteColor -Index (Get-ProfileColorIndex -Id $Id))
}

# The suffix a picked colour adds to the icon file name and the taskbar identity, so both
# change with it (Explorer caches icons by path, Windows caches a button's icon per
# identity). Nothing is added for the automatic colour.

<#
    .SYNOPSIS
        Returns the suffix a picked colour adds to icon file names and taskbar identities.
    .PARAMETER Id
        The profile id.
    .OUTPUTS
        [string] '-c<index>' for a picked colour, empty for the automatic one.
#>
function Get-ProfileColorSuffix {
    param([Parameter(Mandatory)][string]$Id)
    $picked = Get-ProfileChosenColor -Id $Id
    if ($picked -ge 0) { return "-c$picked" }
    return ''
}

<#
    .SYNOPSIS
        Picks the letter shown on a profile's badge.
    .DESCRIPTION
        The first letter or digit in the label, upper-cased; the first character when there
        is none.
    .PARAMETER Label
        The profile's display name.
    .OUTPUTS
        [string] one character.
#>
function Get-BadgeLetter {
    param([string]$Label)
    $c = @($Label.ToCharArray() | Where-Object { [char]::IsLetterOrDigit($_) }) | Select-Object -First 1
    if (-not $c) { $c = $Label.Substring(0, 1) }
    return ([string]$c).ToUpperInvariant()
}

<#
    .SYNOPSIS
        Returns Claude's own icon as a bitmap, cached for the process.
    .DESCRIPTION
        Extracts the 256 px icon from Claude.exe, falling back to the file's associated icon
        when that fails.
    .OUTPUTS
        [System.Drawing.Bitmap] shared by all callers; not to be disposed.
#>
function Get-ClaudeBaseBitmap {
    if ($script:BaseBitmap) { return $script:BaseBitmap }
    Initialize-Native
    $handles = New-Object IntPtr[] 1
    $ids     = New-Object uint32[] 1
    $n = [Native.WinApi]::PrivateExtractIcons($script:ClaudeExe, 0, 256, 256, $handles, $ids, 1, 0)
    if ($n -ge 1 -and $handles[0] -ne [IntPtr]::Zero) {
        $script:BaseBitmap = ([System.Drawing.Icon]::FromHandle($handles[0])).ToBitmap()
        [Native.WinApi]::DestroyIcon($handles[0]) | Out-Null
    } else {
        $script:BaseBitmap = ([System.Drawing.Icon]::ExtractAssociatedIcon($script:ClaudeExe)).ToBitmap()
    }
    return $script:BaseBitmap
}

<#
    .SYNOPSIS
        Draws Claude's icon at one size, with a coloured letter badge in the corner.
    .DESCRIPTION
        Without a letter only the plain icon is drawn. Below 24 px the badge circle is drawn
        without its letter.
    .PARAMETER Size
        Width and height in pixels.
    .PARAMETER Letter
        The badge letter; empty for no badge.
    .PARAMETER Color
        The [System.Drawing.Color] of the badge circle.
    .OUTPUTS
        [System.Drawing.Bitmap] for the caller to dispose.
#>
function New-BadgedBitmap {
    param([Parameter(Mandatory)][int]$Size, [string]$Letter, $Color)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode     = 'AntiAlias'
    $g.InterpolationMode = 'HighQualityBicubic'
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.DrawImage((Get-ClaudeBaseBitmap), 0, 0, $Size, $Size)
    if ($Letter) {
        $d    = [int][math]::Round($Size * 0.6)
        $ring = [math]::Max(1, [int]($Size / 24))
        $g.FillEllipse([System.Drawing.Brushes]::White, $Size - $d - $ring, $Size - $d - $ring, $d + $ring, $d + $ring)
        $brush = New-Object System.Drawing.SolidBrush($Color)
        $g.FillEllipse($brush, $Size - $d, $Size - $d, $d - $ring, $d - $ring)
        # Below this size a letter is an unreadable smudge. The colour alone still tells them apart.
        if ($Size -ge 24) {
            $font = New-Object System.Drawing.Font('Segoe UI Semibold', [single]($d * 0.52), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
            $fmt  = New-Object System.Drawing.StringFormat
            $fmt.Alignment     = 'Center'
            $fmt.LineAlignment = 'Center'
            $rect = New-Object System.Drawing.RectangleF([single]($Size - $d), [single]($Size - $d), [single]($d - $ring), [single]($d - $ring))
            $g.DrawString($Letter, $font, [System.Drawing.Brushes]::White, $rect, $fmt)
            $font.Dispose()
            $fmt.Dispose()
        }
        $brush.Dispose()
    }
    $g.Dispose()
    return $bmp
}

<#
    .SYNOPSIS
        Writes bitmaps to a .ico file as PNG-compressed frames.
    .PARAMETER Frames
        One bitmap per size.
    .PARAMETER Path
        The .ico file to write; an existing one is overwritten.
#>
function Save-IconFile {
    param([Parameter(Mandatory)][System.Drawing.Bitmap[]]$Frames, [Parameter(Mandatory)][string]$Path)
    # PNG-compressed frames, which every Windows version this supports can read.
    $pngs = New-Object System.Collections.Generic.List[byte[]]
    foreach ($f in $Frames) {
        $ms = New-Object System.IO.MemoryStream
        $f.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $pngs.Add($ms.ToArray())
        $ms.Dispose()
    }
    $fs = [System.IO.File]::Create($Path)
    $w  = New-Object System.IO.BinaryWriter($fs)
    try {
        $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$Frames.Count)
        $offset = 6 + 16 * $Frames.Count
        for ($i = 0; $i -lt $Frames.Count; $i++) {
            $dim = $(if ($Frames[$i].Width -ge 256) { 0 } else { $Frames[$i].Width })
            $w.Write([byte]$dim); $w.Write([byte]$dim); $w.Write([byte]0); $w.Write([byte]0)
            $w.Write([uint16]1); $w.Write([uint16]32)
            $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
            $offset += $pngs[$i].Length
        }
        foreach ($png in $pngs) { $w.Write($png) }
    } finally {
        $w.Close()
    }
}

<#
    .SYNOPSIS
        Returns the .ico file for a profile, making it when needed.
    .DESCRIPTION
        Icons live in .switcher\icons as <id>-<letter>[-c<n>].ico (<id>.ico for Default,
        which has no badge), so a rename or colour change gives a new path that Explorer has
        not cached. When a file is made, the profile's older icons are deleted first. Frames
        are 16, 24, 32, 48 and 256 px.
    .PARAMETER Target
        A profile object (Id, Name, IsDefault).
    .PARAMETER Refresh
        Make the file again even when it exists.
    .PARAMETER Color
        A badge colour to use instead of the profile's own (the Add account shortcut uses
        green).
    .OUTPUTS
        [string] the path to the .ico file.
#>
function Get-ProfileIconPath {
    param([Parameter(Mandatory)]$Target, [switch]$Refresh, $Color)
    Initialize-Native
    $letter = $(if ($Target.IsDefault) { '' } else { Get-BadgeLetter -Label $Target.Name })
    # The letter is part of the file name because Explorer caches icons by path, so
    # rewriting the same file after a rename would keep showing the old letter.
    $base = $(if ($letter) { "$($Target.Id)-$letter$(Get-ProfileColorSuffix -Id $Target.Id)" } else { $Target.Id })
    $file = Join-Path $script:IconDir "$base.ico"
    if ((Test-Path -LiteralPath $file) -and -not $Refresh) { return $file }

    New-Item -ItemType Directory -Force -Path $script:IconDir | Out-Null
    $stale = '^' + [regex]::Escape($Target.Id) + '(-.(-c\d+)?)?$'
    Get-ChildItem -LiteralPath $script:IconDir -Filter '*.ico' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -match $stale } | Remove-Item -Force -ErrorAction SilentlyContinue

    $color  = $(if ($Color) { $Color } elseif ($letter) { Get-ProfileColor -Id $Target.Id } else { $null })
    $frames = [System.Drawing.Bitmap[]]@(16, 24, 32, 48, 256 | ForEach-Object { New-BadgedBitmap -Size $_ -Letter $letter -Color $color })
    Save-IconFile -Frames $frames -Path $file
    $frames | ForEach-Object { $_.Dispose() }
    return $file
}

# --------------------------------------------------------- taskbar identity --

<#
    Windows groups taskbar buttons by an AppUserModelID, and every Claude window carries the
    same one, so all accounts pile onto one button with one icon. Each extra profile's
    window is given an identity of its own, together with its badged icon, so it gets its
    own button. Default is never touched: it keeps Claude's identity, so a pinned Claude
    icon still matches it.

    The identity is read when the taskbar button is created, so it is best set in the
    moment between Electron creating the window and showing it. A window that is already
    showing has its button rebuilt instead.

    Windows reads a group's icon once per identity and never again. The badge letter is
    therefore part of the identity: a rename that changes the letter moves the window to a
    new identity, which brings the new icon with it. So is a colour picked in Edit, for the
    same reason (Get-ProfileColorSuffix); the automatically assigned colour never changes.

    Original idea and window identity code by Sukarth (Sukarth/Claude-Code-Desktop-Switcher).
#>

$script:TaskbarIdentitySource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace ClaudeSwitcher
{
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    public struct PropertyKey
    {
        public Guid FormatId; public uint PropertyId;
        public PropertyKey(Guid formatId, uint propertyId) { FormatId = formatId; PropertyId = propertyId; }
    }

    [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPropertyStore
    {
        int GetCount(out uint count);
        int GetAt(uint index, out PropertyKey key);
        int GetValue(ref PropertyKey key, IntPtr value);
        int SetValue(ref PropertyKey key, IntPtr value);
        int Commit();
    }

    [ComImport, Guid("0000010b-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPersistFile
    {
        int GetClassID(out Guid classId);
        int IsDirty();
        int Load([MarshalAs(UnmanagedType.LPWStr)] string fileName, uint mode);
        int Save([MarshalAs(UnmanagedType.LPWStr)] string fileName, bool remember);
        int SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string fileName);
        int GetCurFile(out IntPtr fileName);
    }

    [ComImport, Guid("56FDF342-FD6D-11d0-958A-006097C9A090"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ITaskbarList
    {
        int HrInit(); int AddTab(IntPtr hwnd); int DeleteTab(IntPtr hwnd);
        int ActivateTab(IntPtr hwnd); int SetActiveAlt(IntPtr hwnd);
    }

    [ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")] public class TaskbarListClass { }
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")] public class ShellLinkClass { }

    public static class TaskbarIdentity
    {
        static readonly Guid AppUserModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        const uint PidRelaunchCommand = 2, PidRelaunchIcon = 3, PidRelaunchName = 4, PidId = 5;
        const short VT_LPWSTR = 31;
        const uint WM_SETICON = 0x0080, WM_GETICON = 0x007F, GW_OWNER = 4;
        const int GWL_EXSTYLE = -20;
        const long WS_EX_TOOLWINDOW = 0x80L;

        delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int size);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")] static extern IntPtr GetWindowLongPtr64(IntPtr hwnd, int index);
        [DllImport("user32.dll", EntryPoint = "GetWindowLong")] static extern int GetWindowLong32(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("shell32.dll", PreserveSig = false)]
        static extern void SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
        [DllImport("ole32.dll")] static extern int PropVariantClear(IntPtr value);

        static long ExStyle(IntPtr hwnd)
        {
            return IntPtr.Size == 8 ? GetWindowLongPtr64(hwnd, GWL_EXSTYLE).ToInt64() : (long)GetWindowLong32(hwnd, GWL_EXSTYLE);
        }

        static string ClassOf(IntPtr hwnd)
        {
            var name = new StringBuilder(64); GetClassName(hwnd, name, name.Capacity); return name.ToString();
        }

        /// Top-level Electron windows of a process that can have a taskbar button. Hidden
        /// ones are included on request: that is the moment to set an identity.
        public static IntPtr[] WindowsForPid(uint pid, bool includeHidden)
        {
            var found = new List<IntPtr>();
            EnumWindows(delegate(IntPtr hwnd, IntPtr lParam)
            {
                uint owner; GetWindowThreadProcessId(hwnd, out owner);
                if (owner != pid) return true;
                if (!includeHidden && !IsWindowVisible(hwnd)) return true;
                if (GetWindow(hwnd, GW_OWNER) != IntPtr.Zero) return true;
                if ((ExStyle(hwnd) & WS_EX_TOOLWINDOW) != 0) return true;
                if (ClassOf(hwnd) != "Chrome_WidgetWin_1") return true;
                found.Add(hwnd);
                return true;
            }, IntPtr.Zero);
            return found.ToArray();
        }

        public static bool IsVisible(IntPtr hwnd) { return IsWindowVisible(hwnd); }

        // A PROPVARIANT built by hand, because InitPropVariantFromString is an inline SDK
        // helper rather than an export: vt at offset 0, the string pointer at offset 8.
        static void SetString(IPropertyStore store, uint propertyId, string value)
        {
            var key = new PropertyKey(AppUserModel, propertyId);
            IntPtr pv = Marshal.AllocCoTaskMem(32);
            for (int i = 0; i < 32; i++) Marshal.WriteByte(pv, i, 0);
            try
            {
                Marshal.WriteInt16(pv, 0, VT_LPWSTR);
                Marshal.WriteIntPtr(pv, 8, Marshal.StringToCoTaskMemUni(value));   // freed by PropVariantClear
                Marshal.ThrowExceptionForHR(store.SetValue(ref key, pv));
            }
            finally { PropVariantClear(pv); Marshal.FreeCoTaskMem(pv); }
        }

        static string GetString(IPropertyStore store, uint propertyId)
        {
            var key = new PropertyKey(AppUserModel, propertyId);
            IntPtr pv = Marshal.AllocCoTaskMem(32);
            for (int i = 0; i < 32; i++) Marshal.WriteByte(pv, i, 0);
            try
            {
                if (store.GetValue(ref key, pv) != 0) return null;
                if (Marshal.ReadInt16(pv, 0) != VT_LPWSTR) return null;
                return Marshal.PtrToStringUni(Marshal.ReadIntPtr(pv, 8));
            }
            finally { PropVariantClear(pv); Marshal.FreeCoTaskMem(pv); }
        }

        public static void SetWindowIdentity(IntPtr hwnd, string id, string relaunchCommand, string displayName, string iconResource)
        {
            Guid iid = typeof(IPropertyStore).GUID; IPropertyStore store;
            SHGetPropertyStoreForWindow(hwnd, ref iid, out store);
            try
            {
                SetString(store, PidId, id);
                SetString(store, PidRelaunchCommand, relaunchCommand);
                SetString(store, PidRelaunchName, displayName);
                SetString(store, PidRelaunchIcon, iconResource);
                Marshal.ThrowExceptionForHR(store.Commit());
            }
            finally { Marshal.ReleaseComObject(store); }
        }

        public static string GetWindowIdentity(IntPtr hwnd)
        {
            Guid iid = typeof(IPropertyStore).GUID; IPropertyStore store;
            SHGetPropertyStoreForWindow(hwnd, ref iid, out store);
            try { return GetString(store, PidId); }
            finally { Marshal.ReleaseComObject(store); }
        }

        /// The identity of a .lnk, so a pinned copy of it shares a button with its window.
        public static void SetShortcutIdentity(string path, string id)
        {
            object link = new ShellLinkClass();
            try
            {
                var file = (IPersistFile)link;
                Marshal.ThrowExceptionForHR(file.Load(path, 0x00000002));   // STGM_READWRITE
                var store = (IPropertyStore)link;
                SetString(store, PidId, id);
                Marshal.ThrowExceptionForHR(store.Commit());
                Marshal.ThrowExceptionForHR(file.Save(path, true));
            }
            finally { Marshal.ReleaseComObject(link); }
        }

        public static string GetShortcutIdentity(string path)
        {
            object link = new ShellLinkClass();
            try
            {
                Marshal.ThrowExceptionForHR(((IPersistFile)link).Load(path, 0));   // STGM_READ
                return GetString((IPropertyStore)link, PidId);
            }
            finally { Marshal.ReleaseComObject(link); }
        }

        /// Only for a visible window: AddTab on a hidden one would leave a phantom button.
        public static void RebuildTaskbarButton(IntPtr hwnd)
        {
            var taskbar = (ITaskbarList)new TaskbarListClass();
            try { taskbar.HrInit(); taskbar.DeleteTab(hwnd); taskbar.AddTab(hwnd); }
            finally { Marshal.ReleaseComObject(taskbar); }
        }

        public static IntPtr GetIcon(IntPtr hwnd) { return SendMessage(hwnd, WM_GETICON, (IntPtr)1, IntPtr.Zero); }

        public static void SetIcon(IntPtr hwnd, IntPtr icon)
        {
            SendMessage(hwnd, WM_SETICON, (IntPtr)0, icon);
            SendMessage(hwnd, WM_SETICON, (IntPtr)1, icon);
        }
    }
}
'@

# Compiled in memory, only on the paths that tag a window or a shortcut.

<#
    .SYNOPSIS
        Compiles the ClaudeSwitcher.TaskbarIdentity helper class, once per process.
#>
function Initialize-TaskbarIdentity {
    if ('ClaudeSwitcher.TaskbarIdentity' -as [type]) { return }
    Add-Type -TypeDefinition $script:TaskbarIdentitySource
}

<#
    .SYNOPSIS
        Builds the AppUserModelID that gives a profile's windows their own taskbar button.
    .DESCRIPTION
        The shape is ClaudeProfileSwitcher.Profile<readable id>.h<hash>.b<letter code>, plus
        .c<n> for a picked colour. The readable part keeps up to 32 letters and digits of
        the id; the first 10 hex digits of the id's SHA-256 keep it unique. The badge letter
        and colour are included because Windows caches a group's icon per identity.
    .PARAMETER Target
        A profile object (Id, Name).
    .OUTPUTS
        [string]
#>
function Get-ProfileAumid {
    # Unique per profile (the readable part loses spaces and symbols, the hash does not) and
    # per badge letter. Letters only, digits and dots, well under the 128 character limit.
    param([Parameter(Mandatory)]$Target)
    $readable = ($Target.Id -replace '[^A-Za-z0-9]', '')
    if ($readable.Length -gt 32) { $readable = $readable.Substring(0, 32) }
    $sha  = [System.Security.Cryptography.SHA256]::Create()
    $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Target.Id))).Replace('-', '').Substring(0, 10)
    $sha.Dispose()
    $letter = [int][char](Get-BadgeLetter -Label $Target.Name)
    return ('ClaudeProfileSwitcher.Profile{0}.h{1}.b{2:x4}' -f $readable, $hash, $letter) + (Get-ProfileColorSuffix -Id $Target.Id).Replace('-', '.')
}

<#
    .SYNOPSIS
        Returns the command a pinned taskbar button runs to open the profile.
    .DESCRIPTION
        The same launcher command as the profile's shortcuts, with -Launch <id>.
    .PARAMETER Target
        A profile object.
    .OUTPUTS
        [string] the quoted executable followed by its arguments.
#>
function Get-ProfileRelaunchCommand {
    # What a pinned taskbar button runs: the same launcher as the profile's shortcuts.
    param([Parameter(Mandatory)]$Target)
    $cmd = Get-LauncherCommand -ScriptArgs "-Launch `"$($Target.Id)`""
    return "`"$($cmd.Execute)`" $($cmd.Argument)"
}

# Icon handles live as long as this process: a window draws with the handle it was given,
# so it must not be freed while any window may still use it. One per profile and letter.
$script:IdentityIcons = @{}

<#
    .SYNOPSIS
        Returns an icon handle for a profile's badged icon, for WM_SETICON.
    .DESCRIPTION
        Drawn at 256 px. Handles are cached in $script:IdentityIcons per profile, letter and
        colour and never freed, because windows go on drawing with them.
    .PARAMETER Target
        A profile object (Id, Name).
    .OUTPUTS
        [IntPtr] an HICON.
#>
function Get-ProfileIconHandle {
    param([Parameter(Mandatory)]$Target)
    # Loads System.Drawing, which Get-ProfileColor needs: -Launch reaches here before
    # anything else in that process has loaded it.
    Initialize-Native
    $letter = Get-BadgeLetter -Label $Target.Name
    $key = "$($Target.Id)|$letter$(Get-ProfileColorSuffix -Id $Target.Id)"
    if (-not $script:IdentityIcons.ContainsKey($key)) {
        # 256 px: Windows 11 applies a smaller WM_SETICON icon to the window frame only
        # and leaves the taskbar button as it was.
        $bmp = New-BadgedBitmap -Size 256 -Letter $letter -Color (Get-ProfileColor -Id $Target.Id)
        $script:IdentityIcons[$key] = $bmp.GetHicon()
        $bmp.Dispose()
    }
    return $script:IdentityIcons[$key]
}

# Tags every window of one profile's process that lacks the profile's identity or icon.
# Returns whether a visible window carries the identity now.

<#
    .SYNOPSIS
        Gives a profile's Claude windows the profile's taskbar identity and icon.
    .DESCRIPTION
        Does nothing for Default. Every top-level Electron window of the process, hidden
        ones included, that lacks the identity gets it (with relaunch command, name and icon
        resource) and the icon, and a visible one has its taskbar button rebuilt. A window
        that has the identity but another icon handle only gets the icon. Errors on a single
        window are ignored.
    .PARAMETER Target
        A profile object.
    .PARAMETER ProcessId
        The profile's main Claude process.
    .OUTPUTS
        [bool] $true when a visible window carries the identity now; always $true for
        Default.
#>
function Update-ProfileWindowIdentity {
    param([Parameter(Mandatory)]$Target, [Parameter(Mandatory)][int]$ProcessId)
    if ($Target.IsDefault) { return $true }
    Initialize-TaskbarIdentity
    $want  = Get-ProfileAumid -Target $Target
    $icon  = Get-ProfileIconHandle -Target $Target
    $shown = $false
    foreach ($hwnd in [ClaudeSwitcher.TaskbarIdentity]::WindowsForPid([uint32]$ProcessId, $true)) {
        try {
            if ([ClaudeSwitcher.TaskbarIdentity]::GetWindowIdentity($hwnd) -ne $want) {
                [ClaudeSwitcher.TaskbarIdentity]::SetWindowIdentity($hwnd, $want, (Get-ProfileRelaunchCommand -Target $Target),
                    "Claude - $($Target.Name)", "$(Get-ProfileIconPath -Target $Target),0")
                [ClaudeSwitcher.TaskbarIdentity]::SetIcon($hwnd, $icon)
                if ([ClaudeSwitcher.TaskbarIdentity]::IsVisible($hwnd)) { [ClaudeSwitcher.TaskbarIdentity]::RebuildTaskbarButton($hwnd) }
            } elseif ([ClaudeSwitcher.TaskbarIdentity]::GetIcon($hwnd) -ne $icon) {
                # Tagged by a shortcut's -Launch, which has exited since, and its icon handle
                # with it. This process outlives that one, so it supplies the icon from now on.
                [ClaudeSwitcher.TaskbarIdentity]::SetIcon($hwnd, $icon)
            }
            if ([ClaudeSwitcher.TaskbarIdentity]::IsVisible($hwnd)) { $shown = $true }
        } catch { }
    }
    return $shown
}

<#
    .SYNOPSIS
        Tags the windows of every running profile other than Default.
    .DESCRIPTION
        Calls Update-ProfileWindowIdentity for each and ignores failures. Uses
        Get-ProfileList, so it asks WMI.
#>
function Update-RunningProfileIdentity {
    foreach ($p in @(Get-ProfileList | Where-Object { $_.Pid -and -not $_.IsDefault })) {
        try { Update-ProfileWindowIdentity -Target $p -ProcessId $p.Pid | Out-Null } catch { }
    }
}

# Watches one launch for the window Claude is about to show. Polled every 150 ms by the
# caller, so the window is usually tagged before its taskbar button exists.

<#
    .SYNOPSIS
        Creates the state for watching one launch until its window can be tagged.
    .DESCRIPTION
        Also records whether this launch made the Start menu shortcut
        ($script:ShortcutJustCreated); Step-IdentityWatch then rebuilds the button once more
        a few seconds later.
    .PARAMETER Target
        The profile launched.
    .PARAMETER Process
        The started process, if known. Without it the process is looked up by profile
        folder.
    .PARAMETER Seconds
        How long the watch lasts. Default 25.
    .OUTPUTS
        [pscustomobject] to pass to Step-IdentityWatch.
#>
function New-IdentityWatch {
    param([Parameter(Mandatory)]$Target, $Process, [int]$Seconds = 25)
    return [pscustomobject]@{
        Target     = $Target
        Process    = $Process
        ProcessId  = $(if ($Process) { $Process.Id } else { 0 })
        Until      = (Get-Date).AddSeconds($Seconds)
        NextLookup = [datetime]::MinValue
        # Set when this launch created the Start menu shortcut: see Step-IdentityWatch.
        Rebuild    = [bool]$script:ShortcutJustCreated
        RebuildAt  = $null
    }
}

# One poll. Returns $true when the watch is over: the window is tagged and showing, or
# time ran out.

<#
    .SYNOPSIS
        Runs one poll of an identity watch.
    .DESCRIPTION
        When the started process has exited (the launch was handed to a copy already
        running), the profile's process is looked up through WMI, at most once a second. Its
        windows are then tagged. When the watch made the Start menu shortcut, the taskbar
        button is rebuilt once more about 5 seconds after the window shows, so it picks up
        the shortcut's icon.
    .PARAMETER Watch
        The object from New-IdentityWatch; updated in place.
    .OUTPUTS
        [bool] $true when the watch is over: the window is tagged and showing, or time ran
        out.
#>
function Step-IdentityWatch {
    param([Parameter(Mandatory)]$Watch)
    if ((Get-Date) -gt $Watch.Until) { return $true }
    if ($Watch.Process -and $Watch.Process.HasExited) { $Watch.Process = $null; $Watch.ProcessId = 0 }
    if (-not $Watch.ProcessId) {
        # Handed to a copy that was already running, or started through a stub. Found by
        # its profile folder instead, at most once a second since that asks WMI.
        if ((Get-Date) -lt $Watch.NextLookup) { return $false }
        $Watch.NextLookup = (Get-Date).AddSeconds(1)
        $Watch.ProcessId  = [int]((Get-RunningProfileMap)[$Watch.Target.Path.TrimEnd('\')])
        if (-not $Watch.ProcessId) { return $false }
    }
    $shown = Update-ProfileWindowIdentity -Target $Watch.Target -ProcessId $Watch.ProcessId
    if (-not $shown -or -not $Watch.Rebuild) { return $shown }
    # Windows indexes a new Start menu shortcut a few seconds after it is written, and a
    # button created before that shows Claude's plain icon. Rebuilt once, a little later,
    # it picks up the shortcut's badge.
    if (-not $Watch.RebuildAt) { $Watch.RebuildAt = (Get-Date).AddSeconds(5); return $false }
    if ((Get-Date) -lt $Watch.RebuildAt) { return $false }
    foreach ($hwnd in [ClaudeSwitcher.TaskbarIdentity]::WindowsForPid([uint32]$Watch.ProcessId, $false)) {
        try { [ClaudeSwitcher.TaskbarIdentity]::RebuildTaskbarButton($hwnd) } catch { }
    }
    return $true
}

# ---------------------------------------------------------------- shortcuts --

<#
    .SYNOPSIS
        Returns the current user's desktop and Start menu Programs folders.
    .OUTPUTS
        [string[]]
#>
function Get-ShortcutDirs {
    return @([Environment]::GetFolderPath('Desktop'), (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'))
}

<#
    .SYNOPSIS
        Returns the script that shortcuts and handlers should run.
    .DESCRIPTION
        The installed copy when it exists, otherwise this script.
    .OUTPUTS
        [string] the path.
#>
function Get-LauncherScript {
    # Shortcuts point at the installed copy when there is one, so moving or deleting
    # the folder the switcher was downloaded to cannot break them.
    if (Test-Path -LiteralPath $script:InstalledScript) { return $script:InstalledScript }
    return $script:ScriptPath
}

$script:ShortcutStyles = @('headless', 'hidden', 'plain')

<#
    .SYNOPSIS
        Returns the launcher style from the ShortcutStyle setting.
    .OUTPUTS
        'headless', 'hidden' or 'plain'; 'headless' when unset or unknown.
#>
function Get-ShortcutStyle {
    $style = [string](Get-Setting 'ShortcutStyle')
    if ($script:ShortcutStyles -contains $style) { return $style }
    return 'headless'
}

# How everything that starts this script is built: shortcuts, the taskbar relaunch
# command, the claude:// handler and the watchdog task. The style comes from settings.json:
#   headless  conhost --headless powershell ...: nothing flashes on screen, and no hidden
#             show state lands in STARTUPINFO for the windows we open afterwards to inherit.
#   hidden    powershell -WindowStyle Hidden ...: no conhost; a console may flicker.
#   plain     hidden, without -ExecutionPolicy Bypass: needs a policy that runs the
#             installed copy, such as RemoteSigned (-Install unblocks the file).
# Some antivirus products delete the first shape as a trojan pattern (issue #10); the
# others exist for them. Returns Execute, Argument and, for a visible console, WindowStyle.

<#
    .SYNOPSIS
        Builds the command that runs this script from a shortcut, task or handler.
    .DESCRIPTION
        headless runs conhost --headless powershell on Windows 10 1809 (build 17763) and
        later when conhost.exe exists, and falls back to the hidden shape otherwise. hidden
        runs powershell -WindowStyle Hidden. plain is hidden without -ExecutionPolicy
        Bypass. All add -NoProfile -File with Get-LauncherScript.
    .PARAMETER ScriptArgs
        Arguments for this script, already quoted.
    .PARAMETER Visible
        For a window the user should see. Outside the headless shape, -WindowStyle Hidden is
        left out and a minimized console (WindowStyle 7) is asked for instead.
    .OUTPUTS
        A hashtable with Execute, Argument and WindowStyle ($null unless Visible applies).
#>
function Get-LauncherCommand {
    param([string]$ScriptArgs, [switch]$Visible)
    $ps      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $style   = Get-ShortcutStyle
    $policy  = $(if ($style -eq 'plain') { '' } else { '-ExecutionPolicy Bypass ' })
    $cmd     = ("-NoProfile $policy-File `"$(Get-LauncherScript)`" $ScriptArgs").TrimEnd()
    if ($style -eq 'headless' -and [Environment]::OSVersion.Version.Build -ge 17763 -and (Test-Path -LiteralPath $conhost)) {
        return @{ Execute = $conhost; Argument = "--headless `"$ps`" $cmd"; WindowStyle = $null }
    }
    if ($Visible) { return @{ Execute = $ps; Argument = $cmd; WindowStyle = 7 } }   # minimised, so the console never flashes into view
    return @{ Execute = $ps; Argument = "-WindowStyle Hidden $cmd"; WindowStyle = $null }
}

<#
    .SYNOPSIS
        Points a shortcut at the launcher command.
    .DESCRIPTION
        Sets the shortcut's TargetPath and Arguments, and its WindowStyle when the command
        has one.
    .PARAMETER Link
        A WScript.Shell shortcut object.
    .PARAMETER ScriptArgs
        Arguments for this script.
    .PARAMETER Window
        Use the visible-window shape (Get-LauncherCommand -Visible).
#>
function Set-LauncherTarget {
    param([Parameter(Mandatory)]$Link, [string]$ScriptArgs, [switch]$Window)
    $cmd = Get-LauncherCommand -ScriptArgs $ScriptArgs -Visible:$Window
    $Link.TargetPath = $cmd.Execute
    $Link.Arguments  = $cmd.Argument
    if ($cmd.WindowStyle) { $Link.WindowStyle = $cmd.WindowStyle }
}

<#
    .SYNOPSIS
        Creates or replaces a profile's 'Claude - <name>.lnk' shortcut.
    .DESCRIPTION
        Default on the Store build opens shell:AppsFolder through explorer.exe. Every other
        profile runs this script with -Launch <id>, so Claude.exe is found at click time and
        an open profile is brought forward. The icon is the profile's badged .ico. Profiles
        other than Default also get their AppUserModelID on the shortcut, so a pinned copy
        shares the window's taskbar button; a failure there is ignored.
    .PARAMETER Target
        A profile object.
    .PARAMETER Directory
        The folder to create it in; created when missing.
    .OUTPUTS
        [string] the shortcut's full path.
#>
function New-ProfileShortcut {
    param(
        [Parameter(Mandatory)]$Target,
        [Parameter(Mandatory)][string]$Directory
    )
    if (-not (Test-Path -LiteralPath $Directory)) { New-Item -ItemType Directory -Path $Directory -Force | Out-Null }
    $shell = New-Object -ComObject WScript.Shell
    $link  = $shell.CreateShortcut((Join-Path $Directory "Claude - $($Target.Name).lnk"))

    if ($Target.IsDefault -and $script:ClaudeApp.Kind -eq 'Msix') {
        $link.TargetPath = 'explorer.exe'
        $link.Arguments  = "shell:AppsFolder\$($script:ClaudeApp.AppUserModelId)"
    } else {
        # Re-runs this script so the executable path is resolved at click time, which
        # keeps the shortcut working across Claude updates, and so a click on a profile
        # that is already open brings its window forward.
        Set-LauncherTarget -Link $link -ScriptArgs "-Launch `"$($Target.Id)`""
    }

    $link.IconLocation     = "$(Get-ProfileIconPath -Target $Target),0"
    $link.Description      = "Open Claude with the '$($Target.Name)' account"
    $link.WorkingDirectory = $script:SwitcherHome
    New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
    $link.Save()
    if (-not $Target.IsDefault) {
        # The window's identity, so a pinned copy of this shortcut shares its button
        # instead of sitting beside it. Cosmetic, so a failure leaves a plain shortcut.
        try {
            Initialize-TaskbarIdentity
            [ClaudeSwitcher.TaskbarIdentity]::SetShortcutIdentity($link.FullName, (Get-ProfileAumid -Target $Target))
        } catch { }
    }
    return $link.FullName
}

<#
    .SYNOPSIS
        Deletes a profile's shortcuts from the desktop and Start menu.
    .PARAMETER Label
        The display name the shortcuts are named after.
    .OUTPUTS
        The paths of the shortcuts deleted.
#>
function Remove-ProfileShortcuts {
    param([Parameter(Mandatory)][string]$Label)
    foreach ($dir in Get-ShortcutDirs) {
        $lnk = Join-Path $dir "Claude - $Label.lnk"
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force; $lnk }
    }
}

<#
    .SYNOPSIS
        Creates the shortcut that opens the switcher window.
    .DESCRIPTION
        It uses the visible launcher shape and Default's icon.
    .PARAMETER Directory
        The folder to create it in; created when missing.
    .PARAMETER FileName
        The shortcut's file name. Default 'Claude Profile Switcher.lnk'.
    .PARAMETER StartInTray
        Add -Tray, for the Startup folder.
    .OUTPUTS
        [string] the shortcut's full path.
#>
function New-SwitcherShortcut {
    param([Parameter(Mandatory)][string]$Directory, [string]$FileName = 'Claude Profile Switcher.lnk', [switch]$StartInTray)
    if (-not (Test-Path -LiteralPath $Directory)) {
        New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    }
    $shell = New-Object -ComObject WScript.Shell
    $link  = $shell.CreateShortcut((Join-Path $Directory $FileName))
    Set-LauncherTarget -Link $link -ScriptArgs $(if ($StartInTray) { '-Tray' } else { '' }) -Window
    $link.IconLocation     = "$(Get-ProfileIconPath -Target (Resolve-ClaudeProfile -Name $script:DefaultName -SkipStatus)),0"
    $link.Description      = 'Switch between Claude desktop accounts'
    New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
    $link.WorkingDirectory = $script:SwitcherHome
    $link.Save()
    return $link.FullName
}

<#
    .SYNOPSIS
        Creates the 'Claude - Add account' shortcut, which runs -AddAccount.
    .DESCRIPTION
        Its icon is Claude's with a green '+' badge.
    .PARAMETER Directory
        The folder to create it in; created when missing.
    .OUTPUTS
        [string] the shortcut's full path.
#>
function New-AddAccountShortcut {
    param([Parameter(Mandatory)][string]$Directory)
    Initialize-Native
    if (-not (Test-Path -LiteralPath $Directory)) { New-Item -ItemType Directory -Path $Directory -Force | Out-Null }
    $shell = New-Object -ComObject WScript.Shell
    $link  = $shell.CreateShortcut((Join-Path $Directory 'Claude - Add account.lnk'))
    Set-LauncherTarget -Link $link -ScriptArgs '-AddAccount'
    $plus = [pscustomobject]@{ Id = 'add-account'; Name = '+'; IsDefault = $false }
    $link.IconLocation     = "$(Get-ProfileIconPath -Target $plus -Color ([System.Drawing.Color]::FromArgb(46, 125, 74))),0"
    $link.Description      = 'Sign in to another Claude account in its own window'
    New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
    $link.WorkingDirectory = $script:SwitcherHome
    $link.Save()
    return $link.FullName
}

<#
    .SYNOPSIS
        Opens the switcher window in a new process.
    .DESCRIPTION
        Uses the visible launcher shape; a console that is not headless starts minimized.
#>
function Start-SwitcherWindow {
    $cmd = Get-LauncherCommand -Visible
    if ($cmd.WindowStyle) { Start-Process -FilePath $cmd.Execute -ArgumentList $cmd.Argument -WindowStyle Minimized }
    else { Start-Process -FilePath $cmd.Execute -ArgumentList $cmd.Argument }
}

<#
    .SYNOPSIS
        Returns where the 'Start with Windows' shortcut goes in the Startup folder.
    .DESCRIPTION
        Only the path; whether the file exists is up to the caller to check.
    .OUTPUTS
        [string]
#>
function Get-StartupShortcutPath {
    return (Join-Path ([Environment]::GetFolderPath('Startup')) 'Claude Profile Switcher.lnk')
}

<#
    .SYNOPSIS
        Changes a profile's display name and remakes its shortcuts under the new name.
    .DESCRIPTION
        The folder and id stay the same. Shortcuts named after the old label are deleted and
        made again in the same folders. Throws the Test-ProfileName message when the name is
        refused.
    .PARAMETER Target
        The profile object.
    .PARAMETER NewName
        The new display name.
    .OUTPUTS
        The updated profile object.
#>
function Rename-ClaudeProfile {
    param([Parameter(Mandatory)]$Target, [Parameter(Mandatory)][string]$NewName)
    $err = Test-ProfileName -Name $NewName -ExceptId $Target.Id
    if ($err) { throw $err }
    $removed = @(Remove-ProfileShortcuts -Label $Target.Name)
    Set-ProfileLabel -Id $Target.Id -Label $NewName
    $renamed = Resolve-ClaudeProfile -Name $Target.Id -SkipStatus
    # Shortcuts are named after the label, so put back any we just took away.
    foreach ($lnk in $removed) { New-ProfileShortcut -Target $renamed -Directory (Split-Path $lnk -Parent) | Out-Null }
    return $renamed
}

<#
    .SYNOPSIS
        Deletes a profile's folder, shortcuts, icons and settings.
    .DESCRIPTION
        Refuses Default, a running profile, and any path that is not one of the switcher's
        own profile folders (ClaudeProfile-<id> under %LOCALAPPDATA%, or <id> under
        ClaudeProfiles). Also removes the junction at the old place, the label, and the
        ChosenColors, ProfileEnv, ProfileArgs and KeepRunning entries, then brings the
        watchdog task in line. The automatic Colors entry is kept.
    .PARAMETER Target
        The profile object.
#>
function Remove-ClaudeProfile {
    param([Parameter(Mandatory)]$Target)
    if ($Target.IsDefault) { throw 'The Default profile cannot be deleted.' }
    $path = Get-ProfilePath -Id $Target.Id
    # Never recurse into anything but a profile folder of ours: ClaudeProfile-<id> directly
    # under %LOCALAPPDATA%, or <id> in the old place.
    $leaf = Split-Path $path -Leaf; $parent = Split-Path $path -Parent
    $ours = ($parent -eq $env:LOCALAPPDATA.TrimEnd('\') -and $leaf -eq ($script:ProfileDirPrefix + $Target.Id)) -or
            ($parent -eq $script:ProfileRoot -and $leaf -eq $Target.Id)
    if ($Target.Id -match '^\.|[\\/]' -or -not $ours) {
        throw "Refusing to delete '$path'."
    }
    if ((Get-RunningProfileMap)[$path.TrimEnd('\')]) {
        throw "Close the '$($Target.Name)' window before deleting it."
    }
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
    # The Store build can keep part of a profile in the package's LocalCache, its sign-in
    # included (see Get-ProfileDataPath). Left there, the next account given this name, which
    # Add account reuses, would find it again. Both places are cleared: the current one, and
    # the old ClaudeProfiles\<id> one that Move-LegacyProfileFolder leaves when it cannot move
    # it (the Id was checked above: no dots in front, no separators).
    if ($script:ClaudeApp.Kind -eq 'Msix') {
        $cacheLocal = Join-Path (Get-PackageCachePath) 'Local'
        $redirectedParts = @((Join-Path $cacheLocal ($script:ProfileDirPrefix + $Target.Id)), (Join-Path $cacheLocal "ClaudeProfiles\$($Target.Id)"))
        $localPrefix = $env:LOCALAPPDATA.TrimEnd('\') + '\'
        if ($path.StartsWith($localPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $redirectedParts += Join-Path $cacheLocal $path.Substring($localPrefix.Length)
        }
        foreach ($redirected in ($redirectedParts | Select-Object -Unique)) {
            if (Test-Path -LiteralPath $redirected) { Remove-Item -LiteralPath $redirected -Recurse -Force }
        }
    }
    # Takes the junction at the old place with it (Directory.Delete leaves its target alone).
    $link = Join-Path $script:ProfileRoot $Target.Id
    if (Test-Junction $link) { [IO.Directory]::Delete($link, $false) }
    Remove-ProfileShortcuts -Label $Target.Name | Out-Null
    $stale = '^' + [regex]::Escape($Target.Id) + '(-.(-c\d+)?)?$'
    Get-ChildItem -LiteralPath $script:IconDir -Filter '*.ico' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -match $stale } | Remove-Item -Force -ErrorAction SilentlyContinue
    Set-ProfileLabel -Id $Target.Id -Label $null
    foreach ($setting in 'ChosenColors', 'ProfileEnv', 'ProfileArgs', 'KeepRunning') { Set-ProfileMapEntry -Setting $setting -Id $Target.Id -Value $null }
    # Add account reuses names, so a later account would otherwise inherit this one's links.
    if ((Get-Setting 'OpenLinksIn') -eq $Target.Id) { Set-Setting 'OpenLinksIn' $null }
    try { Sync-Watchdog } catch { }
}

<#
    .SYNOPSIS
        Installs the switcher for the current user and refreshes its shortcuts.
    .DESCRIPTION
        Copies this script to .switcher\ClaudeSwitcher.ps1 (unless it is running from there)
        and unblocks it, creates the switcher shortcut on the desktop and in the Start menu
        and the Add account shortcut in the Start menu, remakes the Startup shortcut if
        there is one, and remakes any profile shortcuts already on the desktop or in the
        Start menu so they point at the installed copy.
    .OUTPUTS
        The paths of the shortcuts made, apart from the Startup one.
#>
function Install-Switcher {
    New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
    if ($script:ScriptPath -ne $script:InstalledScript) {
        Copy-Item -LiteralPath $script:ScriptPath -Destination $script:InstalledScript -Force
        try { Unblock-File -LiteralPath $script:InstalledScript } catch { }
    }
    New-SwitcherShortcut -Directory ([Environment]::GetFolderPath('Desktop'))
    New-SwitcherShortcut -Directory (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs')
    # Lets people add an account from Start search without opening the switcher first.
    New-AddAccountShortcut -Directory (Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs')
    if (Test-Path -LiteralPath (Get-StartupShortcutPath)) {
        New-SwitcherShortcut -Directory ([Environment]::GetFolderPath('Startup')) -StartInTray | Out-Null
    }
    # Shortcuts made earlier may still point at wherever the script was downloaded to.
    foreach ($p in (Get-ProfileList -SkipStatus)) {
        foreach ($dir in Get-ShortcutDirs) {
            if (Test-Path -LiteralPath (Join-Path $dir "Claude - $($p.Name).lnk")) {
                New-ProfileShortcut -Target $p -Directory $dir
            }
        }
    }
}

# ----------------------------------------------------------------- watchdog --

<#
    When the Claude desktop app installs an update while idle, Windows closes every copy
    of it, extra accounts included, and the app brings back only its own, Default. The
    same happens at logoff and restart. A kept account (KeepRunning in settings.json) is
    reopened by a per-user scheduled task that runs -Watch every two minutes and at logon.
    It acts only when the account's own log ends in a forced close, never after a quit
    by the user, and not while an update is still being applied.

    Design and the log markers by mafarhan-avn (issue #9), who traced a night of outages
    through the AppX and main.log entries.
#>
$script:WatchdogTaskName  = 'Claude Profile Switcher watchdog'
$script:WatchdogLogPath   = Join-Path $script:SwitcherHome 'watchdog.log'
$script:WatchdogStatePath = Join-Path $script:SwitcherHome 'watchdog-state.json'
# Seen in main.log on Claude 3.16xx (Store build). The newest line that carries any of
# them decides. A user's own quit logs the first two; nothing else matches them, in
# particular not "beforeQuitForUpdate handler fired".
$script:UserQuitMarkers    = @('beforeQuit: handler fired', 'willQuit: handler fired')
$script:ForcedCloseMarkers = @('Windows session ending', 'going down for update', 'beforeQuitForUpdate', '[stealth-update]')

<#
    .SYNOPSIS
        Appends a timestamped line to watchdog.log.
    .DESCRIPTION
        The log is deleted and started over once it passes 100 KB. Any failure is ignored.
    .PARAMETER Message
        The text to log.
#>
function Write-WatchdogLog {
    param([string]$Message)
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:WatchdogLogPath -Parent) | Out-Null
        if ((Test-Path -LiteralPath $script:WatchdogLogPath) -and (Get-Item -LiteralPath $script:WatchdogLogPath).Length -gt 100KB) {
            Remove-Item -LiteralPath $script:WatchdogLogPath -Force
        }
        Add-Content -LiteralPath $script:WatchdogLogPath -Value ('[{0}] {1}' -f (Get-Date -Format 's'), $Message)
    } catch { }
}

# 'forced', 'user' or 'unknown', from the tail of an account's main.log, newest line
# first. No recognisable line at all means leave the account alone.

<#
    .SYNOPSIS
        Tells from the end of a profile's main.log how Claude last closed.
    .DESCRIPTION
        Reads the lines newest first. The first line holding a user-quit marker gives
        'user'; one holding a forced-close marker (session end or update) gives 'forced'.
    .PARAMETER LogTail
        The last lines of main.log, oldest first.
    .OUTPUTS
        'forced', 'user' or 'unknown'.
#>
function Get-ClaudeExitKind {
    param([string[]]$LogTail)
    for ($i = $LogTail.Count - 1; $i -ge 0; $i--) {
        $line = [string]$LogTail[$i]
        foreach ($m in $script:UserQuitMarkers)    { if ($line.Contains($m)) { return 'user' } }
        foreach ($m in $script:ForcedCloseMarkers) { if ($line.Contains($m)) { return 'forced' } }
    }
    return 'unknown'
}

<#
    .SYNOPSIS
        Reads the last lines of a profile's logs\main.log.
    .DESCRIPTION
        The log is looked for under Get-ProfileDataPath, so the Store build's redirected
        copy is used.
    .PARAMETER Target
        A profile object.
    .PARAMETER Lines
        How many lines to read. Default 40.
    .OUTPUTS
        [string[]] the lines; empty when there is no log.
#>
function Get-ProfileLogTail {
    param([Parameter(Mandatory)]$Target, [int]$Lines = 40)
    $log = Join-Path (Get-ProfileDataPath -Target $Target) 'logs\main.log'
    if (-not (Test-Path -LiteralPath $log)) { return @() }
    return @(Get-Content -LiteralPath $log -Tail $Lines -ErrorAction SilentlyContinue)
}

<#
    .SYNOPSIS
        Returns the profiles marked to be kept running.
    .OUTPUTS
        [hashtable] of profile id to $true, for KeepRunning entries that are exactly $true.
#>
function Get-KeptProfiles {
    $kept = @{}
    foreach ($e in (Get-ProfileMap -Setting 'KeepRunning').GetEnumerator()) { if ($e.Value -eq $true) { $kept[$e.Key] = $true } }
    return $kept
}

<#
    .SYNOPSIS
        Reads when the watchdog last reopened each profile.
    .OUTPUTS
        [hashtable] of profile id to an ISO 8601 time string; empty when watchdog-state.json
        is missing or unreadable.
#>
function Get-WatchdogState {
    $state = @{}
    if (Test-Path -LiteralPath $script:WatchdogStatePath) {
        try { (Get-Content -LiteralPath $script:WatchdogStatePath -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $state[$_.Name] = [string]$_.Value } } catch { }
    }
    return $state
}

<#
    .SYNOPSIS
        Saves the watchdog's reopen times to watchdog-state.json.
    .PARAMETER State
        Profile id to reopen time, as from Get-WatchdogState.
#>
function Set-WatchdogState {
    param([hashtable]$State)
    New-Item -ItemType Directory -Force -Path $script:SwitcherHome | Out-Null
    ($State | ConvertTo-Json) | Set-Content -LiteralPath $script:WatchdogStatePath -Encoding UTF8
}

# Which kept accounts to reopen now: closed, by a forced close, and not reopened in the
# last CooldownMinutes already. Pure, so the tests can feed it cases.

<#
    .SYNOPSIS
        Chooses which kept profiles the watchdog should reopen now.
    .DESCRIPTION
        A profile qualifies when it is kept, not running, its exit kind is 'forced', and it
        was not reopened within the cooldown. A reopen time that cannot be read does not
        hold it back. No I/O, so tests can feed it cases.
    .PARAMETER Profiles
        Profile objects (Id, Pid).
    .PARAMETER Kept
        From Get-KeptProfiles.
    .PARAMETER ExitKinds
        Profile id to 'forced', 'user' or 'unknown'.
    .PARAMETER LastReopened
        From Get-WatchdogState.
    .PARAMETER Now
        The current time.
    .PARAMETER CooldownMinutes
        Minimum minutes between two reopens of one profile. Default 10.
    .OUTPUTS
        The profile objects to reopen.
#>
function Select-WatchdogTargets {
    param([object[]]$Profiles, [hashtable]$Kept, [hashtable]$ExitKinds, [hashtable]$LastReopened, [datetime]$Now, [int]$CooldownMinutes = 10)
    $targets = @()
    foreach ($p in @($Profiles)) {
        if (-not $Kept[$p.Id]) { continue }
        if ($p.Pid) { continue }
        if ($ExitKinds[$p.Id] -ne 'forced') { continue }
        if ($LastReopened.ContainsKey($p.Id)) {
            try { if (([datetime]$LastReopened[$p.Id]) -gt $Now.AddMinutes(-$CooldownMinutes)) { continue } } catch { }
        }
        $targets += $p
    }
    return $targets
}

# The Store package mid-update (its status is not Ok), or an exe that appeared in the
# last minute: the app is still settling and bringing Default back itself. Wait.

<#
    .SYNOPSIS
        Tells whether Claude looks to be in the middle of an update.
    .DESCRIPTION
        True when the Store package's status is not Ok, or when Claude.exe was created less
        than 60 seconds ago.
    .OUTPUTS
        [bool]
#>
function Test-ClaudeUpdating {
    if ($script:ClaudeApp.Kind -eq 'Msix') {
        $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pkg -and "$($pkg.Status)" -ne 'Ok') { return $true }
    }
    try { if ((Get-Item -LiteralPath $script:ClaudeExe).CreationTime -gt (Get-Date).AddSeconds(-60)) { return $true } } catch { }
    return $false
}

# One pass. Returns the names reopened.

<#
    .SYNOPSIS
        Runs one watchdog pass: reopens kept profiles that an update, logoff or restart
        closed.
    .DESCRIPTION
        Does nothing when no profile is kept or Claude is updating. Each chosen profile is
        started minimized, its time saved in watchdog-state.json and the reopen logged, with
        3 seconds between profiles. Failures are logged, not thrown.
    .OUTPUTS
        The names of the profiles reopened.
#>
function Invoke-Watchdog {
    $kept = Get-KeptProfiles
    if (-not $kept.Count) { return @() }
    if (Test-ClaudeUpdating) { Write-WatchdogLog 'Claude is updating; waiting.'; return @() }
    $profiles = @(Get-ProfileList)
    $kinds = @{}
    foreach ($p in $profiles) {
        if ($kept[$p.Id] -and -not $p.Pid) { $kinds[$p.Id] = Get-ClaudeExitKind -LogTail (Get-ProfileLogTail -Target $p) }
    }
    $state   = Get-WatchdogState
    $targets = @(Select-WatchdogTargets -Profiles $profiles -Kept $kept -ExitKinds $kinds -LastReopened $state -Now (Get-Date))
    $done = @()
    foreach ($p in $targets) {
        try {
            # Minimized, and never brought to the front: the PC may be in use.
            Start-ProfileFromConsole -Target $p -Minimized | Out-Null
            $state[$p.Id] = (Get-Date).ToString('o')
            Set-WatchdogState -State $state
            Write-WatchdogLog "Reopened '$($p.Name)': its log ended in a forced close."
            $done += $p.Name
            Start-Sleep -Seconds 3
        } catch {
            Write-WatchdogLog "Could not reopen '$($p.Name)': $($_.Exception.Message)"
        }
    }
    return $done
}

# The task's command: a headless console, this script, -Watch, like the shortcuts.
function Get-WatchdogCommand {
    return (Get-LauncherCommand -ScriptArgs '-Watch')
}

function Test-WatchdogInstalled {
    if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $false }
    return [bool](Get-ScheduledTask -TaskName $script:WatchdogTaskName -ErrorAction SilentlyContinue)
}

# Per user, no admin rights: at logon and every two minutes, one copy at a time, on
# battery too, and never longer than five minutes. -Force replaces an older definition.
function Install-Watchdog {
    if (-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) {
        throw 'The ScheduledTasks module is missing, so the watchdog task cannot be created. It ships with Windows 8 and later.'
    }
    $cmd    = Get-WatchdogCommand
    $action = New-ScheduledTaskAction -Execute $cmd.Execute -Argument $cmd.Argument
    $user   = "$env:USERDOMAIN\$env:USERNAME"
    # No -RepetitionDuration: left out, it repeats indefinitely. [TimeSpan]::MaxValue, the
    # documented-looking alternative, is refused by Task Scheduler as out of range.
    $every  = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
    $logon  = New-ScheduledTaskTrigger -AtLogOn -User $user
    $logon.Repetition = $every.Repetition
    $settings  = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $script:WatchdogTaskName -Action $action -Trigger @($logon, $every) -Settings $settings -Principal $principal -Force | Out-Null
}

function Remove-Watchdog {
    if (Test-WatchdogInstalled) { Unregister-ScheduledTask -TaskName $script:WatchdogTaskName -Confirm:$false }
}

# The task exists exactly while some account is kept running.
function Sync-Watchdog {
    if ((Get-KeptProfiles).Count) { Install-Watchdog } else { Remove-Watchdog }
}

# ---------------------------------------------------- uninstall and doctor --

# Undoes everything the switcher put outside its profiles. Returns one line per thing
# done. Accounts and settings.json stay unless RemoveProfiles asks for them to go.

<#
    .SYNOPSIS
        Removes what the switcher put outside its profile folders.
    .DESCRIPTION
        Turns sign-in routing off and restores Claude's claude:// handler as far as Windows
        allows: while Windows still has the router picked as the default app for claude://,
        that registration is kept, and the choice has to be changed back in Settings >
        Default apps. It also removes the watchdog
        task, the switcher, Add account and profile shortcuts, and the .switcher folder
        (installed copy, icons, logs). Profiles and settings.json are kept unless
        RemoveProfiles is given. Failures to restore routing, remove the task or delete a
        profile are reported in the result rather than thrown.
    .PARAMETER RemoveProfiles
        Also delete every profile but Default (open ones are kept and reported),
        settings.json, the error log, and the ClaudeProfiles folder when it is then empty.
    .OUTPUTS
        A list of strings, one per thing done.
#>
function Uninstall-Switcher {
    param([switch]$RemoveProfiles)
    $done = New-Object System.Collections.Generic.List[string]
    # Routing first: Windows may be pointing claude:// links at the installed copy.
    if ((Test-SignInRoutingOn) -or (Test-Path -LiteralPath (Get-RouterRegistryPath).ProgId)) {
        try { foreach ($line in @(Disable-SignInRouting)) { $done.Add($line) } }
        catch { $done.Add("could not put the claude:// handler back: $($_.Exception.Message)") }
    }
    try { if (Test-WatchdogInstalled) { Remove-Watchdog; $done.Add("removed the task '$($script:WatchdogTaskName)'") } }
    catch { $done.Add("could not remove the watchdog task: $($_.Exception.Message)") }
    foreach ($dir in @(Get-ShortcutDirs) + @([Environment]::GetFolderPath('Startup'))) {
        foreach ($name in 'Claude Profile Switcher.lnk', 'Claude - Add account.lnk') {
            $f = Join-Path $dir $name
            if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; $done.Add("removed $f") }
        }
    }
    foreach ($p in @(Get-ProfileList -SkipStatus)) {
        foreach ($f in @(Remove-ProfileShortcuts -Label $p.Name)) { $done.Add("removed $f") }
    }
    if ($RemoveProfiles) {
        foreach ($p in @(Get-ProfileList | Where-Object { -not $_.IsDefault })) {
            try { Remove-ClaudeProfile -Target $p; $done.Add("deleted the account '$($p.Name)' and its folder") }
            catch { $done.Add("kept '$($p.Name)': $($_.Exception.Message)") }
        }
        # Deleting an account runs Sync-Watchdog, which makes the task again while another
        # account (Default, say) is still marked to keep running. Take it away again, and
        # say so if that fails: the task would point at the script removed below.
        try { if (Test-WatchdogInstalled) { Remove-Watchdog } }
        catch { $done.Add("could not remove the watchdog task: $($_.Exception.Message)") }
    }
    # The switcher's own folder holds the installed copy, which may be this very script.
    # Windows can delete a script that is running, but not a folder that is some process's
    # working directory, which shortcuts make it.
    try { Set-Location -LiteralPath $env:USERPROFILE } catch { }
    if (Test-Path -LiteralPath $script:SwitcherHome) {
        Remove-Item -LiteralPath $script:SwitcherHome -Recurse -Force
        $done.Add("removed $($script:SwitcherHome) (installed copy, icons, logs)")
    }
    if ($RemoveProfiles) {
        foreach ($f in $script:SettingsPath, $script:LogPath) {
            if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; $done.Add("removed $f") }
        }
        $leftover = @(Get-ChildItem -LiteralPath $script:ProfileRoot -Force -ErrorAction SilentlyContinue)
        if ((Test-Path -LiteralPath $script:ProfileRoot) -and -not $leftover.Count) { Remove-Item -LiteralPath $script:ProfileRoot -Force; $done.Add("removed $($script:ProfileRoot)") }
    } else {
        $done.Add("kept your accounts and $($script:SettingsPath); add -RemoveProfiles to delete them")
    }
    return $done
}

# Replaces the Windows user name in a block of text, the one thing in paths that
# identifies a reporter (the issue templates ask for that).

<#
    .SYNOPSIS
        Replaces the Windows user name in a block of text with <user>.
    .DESCRIPTION
        Case-insensitive, anywhere in the text. The text comes back unchanged when USERNAME
        is not set.
    .PARAMETER Text
        The text to clean.
    .OUTPUTS
        [string]
#>
function Hide-UserName {
    param([string]$Text)
    # The profile folder's name too: it keeps the old name after an account is renamed, and
    # can differ from it from the start. Longest first, so neither leaves part of the other.
    $names = @($env:USERNAME, $(if ($env:USERPROFILE) { Split-Path $env:USERPROFILE -Leaf })) |
             Where-Object { $_ } | Sort-Object { $_.Length } -Descending
    foreach ($n in $names) { $Text = $Text -replace ('(?i)' + [regex]::Escape($n)), '<user>' }
    return $Text
}

<#
    .SYNOPSIS
        Returns the last lines of a log file, indented, for the diagnostics report.
    .PARAMETER Path
        The log file.
    .PARAMETER Lines
        How many lines. Default 5.
    .OUTPUTS
        [string[]] the lines; a single '(no <file name>)' line when the file does not exist.
#>
function Get-LogTailText {
    param([Parameter(Mandatory)][string]$Path, [int]$Lines = 5)
    if (-not (Test-Path -LiteralPath $Path)) { return @("  (no $(Split-Path $Path -Leaf))") }
    return @(Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction SilentlyContinue | ForEach-Object { "  $_" })
}

# What a bug report needs, in one block.

<#
    .SYNOPSIS
        Builds the -Doctor report.
    .DESCRIPTION
        Lists the switcher, Windows and PowerShell versions, the Claude install (or why none
        was found), the script paths, shortcut style, sign-in routing, OpenLinksIn, watchdog
        and update state, one line per account, and the last lines of the error, router,
        update and watchdog logs. The user name is replaced with <user>.
    .OUTPUTS
        [string] the report, lines separated by CRLF.
#>
function Get-Diagnostics {
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add("Claude Profile Switcher $($script:SwitcherVersion)")
    $out.Add("Windows $([Environment]::OSVersion.Version), PowerShell $($PSVersionTable.PSVersion)")
    if ($script:ResolveError) { $out.Add("Claude: NOT FOUND ($($script:ResolveError -replace '\s+', ' '))") }
    else { $out.Add("Claude: $($script:ClaudeApp.Kind) $($script:ClaudeApp.Version) at $($script:ClaudeExe)") }
    $out.Add("Script: $($script:ScriptPath)")
    $out.Add("Installed copy: $(if (Test-Path -LiteralPath $script:InstalledScript) { $script:InstalledScript } else { 'none' })")
    $out.Add("Shortcut style: $(Get-ShortcutStyle)")
    try { $out.Add("Sign-in routing: $(Get-RouterStateText)") } catch { $out.Add("Sign-in routing: could not read ($($_.Exception.Message))") }
    try { $out.Add("Other links: $(if ($o = Get-OtherLinkTarget) { "open in '$($o.Name)'" } else { 'open in Default' })") } catch { }
    $out.Add("Watchdog task: $(if (Test-WatchdogInstalled) { 'installed' } else { 'not installed' })")
    $out.Add("Update note: $(if (Test-Path -LiteralPath $script:UpdateInfoPath) { (Get-Content -LiteralPath $script:UpdateInfoPath -Raw) -replace '\s+', ' ' } else { 'none' })")
    $out.Add('')
    $out.Add('Accounts:')
    try {
        $kept = Get-KeptProfiles
        foreach ($p in @(Get-ProfileList)) {
            $flags = @()
            if ($p.IsDefault) { $flags += 'original' }
            if ($kept[$p.Id]) { $flags += 'kept running' }
            # Built apart: inside .Add( ) the commas after -f would be read as more arguments to Add.
            $line = "  {0,-24} {1,-11} {2}{3}" -f "$($p.Name)$(if ($p.Name -ne $p.Id) { " [$($p.Id)]" })", $(if ($p.Pid) { "pid $($p.Pid)" } else { 'stopped' }), $p.Path, $(if ($flags.Count) { "  ($($flags -join ', '))" } else { '' })
            $out.Add($line)
        }
    } catch { $out.Add("  could not list: $($_.Exception.Message)") }
    foreach ($log in @(
        @{ Name = 'Errors';   Path = $script:LogPath },
        @{ Name = 'Router';   Path = $script:RouterLogPath },
        @{ Name = 'Updates';  Path = $script:UpdateLogPath },
        @{ Name = 'Watchdog'; Path = $script:WatchdogLogPath })) {
        $out.Add('')
        $out.Add("$($log.Name) log, last lines:")
        foreach ($line in (Get-LogTailText -Path $log.Path)) { $out.Add($line) }
    }
    return (Hide-UserName -Text ($out -join "`r`n"))
}

# ------------------------------------------------------- Claude Code chats --

<#
    The desktop app keeps one small JSON file per Claude Code chat, at
        <profile>\claude-code-sessions\<account id>\<organisation id>\local_<id>.json
    The chat transcript itself is kept by the Claude Code CLI, outside the profile.
    Copying a chat to another account means placing that file into the other profile's
    store, under the account and organisation that profile is signed in to.
#>

<#
    .SYNOPSIS
        Returns the first non-blank string property of an object, trying the names in order.
    .DESCRIPTION
        Properties that are not strings are passed over.
    .PARAMETER Object
        Any object, typically parsed JSON; $null gives $null.
    .PARAMETER Names
        Property names to try.
    .OUTPUTS
        [string] the value, trimmed, or $null.
#>
function Get-FirstValue {
    param($Object, [string[]]$Names)
    if (-not $Object) { return $null }
    foreach ($n in $Names) {
        $prop = $Object.PSObject.Properties[$n]
        if ($prop -and $prop.Value -is [string] -and $prop.Value.Trim()) { return $prop.Value.Trim() }
    }
    return $null
}

<#
    .SYNOPSIS
        Returns a profile's claude-code-sessions folder.
    .DESCRIPTION
        On the Store build, for a profile under %LOCALAPPDATA%, the redirected folder in the
        package's LocalCache\Local is returned when it exists. Otherwise it is the folder
        inside the profile's own path, which may not exist.
    .PARAMETER TargetProfile
        A profile object.
    .OUTPUTS
        [string] the folder path.
#>
function Get-CodeSessionRoot {
    param([Parameter(Mandatory)]$TargetProfile)
    $root = Join-Path $TargetProfile.Path 'claude-code-sessions'
    # Store apps redirect LocalAppData writes into their package's LocalCache.
    # Keep the launch path unchanged; only resolve where the session files live.
    $localPrefix = $env:LOCALAPPDATA.TrimEnd('\') + '\'
    if ($script:ClaudeApp.Kind -eq 'Msix' -and
        $TargetProfile.Path.StartsWith($localPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $cache = Get-PackageCachePath
        $relative = $TargetProfile.Path.Substring($localPrefix.Length)
        $redirected = Join-Path (Join-Path (Join-Path $cache 'Local') $relative) 'claude-code-sessions'
        if (Test-Path -LiteralPath $redirected -PathType Container) { return $redirected }
    }
    return $root
}

<#
    .SYNOPSIS
        Lists the Claude Code chats stored in a profile.
    .DESCRIPTION
        Reads every <account>\<organisation>\local_*.json under the session root. The title
        is the first of title, name, summary, customTitle or displayName, else 'Chat <id
        prefix>'. The folder is the last part of cwd (or a similar field), or '(no folder)'
        for a scratch workspace. A chat present under several accounts is listed once, as
        its most recently written copy.
    .PARAMETER Source
        A profile object.
    .OUTPUTS
        Objects with File, Account, Org, Title, Folder and Updated, newest first.
#>
function Get-CodeSessions {
    param([Parameter(Mandatory)]$Source)
    $root = Get-CodeSessionRoot -TargetProfile $Source
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    $found = @{}
    Get-ChildItem -LiteralPath $root -Directory | ForEach-Object {
        $account = $_
        Get-ChildItem -LiteralPath $account.FullName -Directory | ForEach-Object {
            $org = $_
            Get-ChildItem -LiteralPath $org.FullName -File -Filter 'local_*.json' | ForEach-Object {
                $data = $null
                try { $data = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
                $folder = Get-FirstValue $data 'cwd', 'workingDirectory', 'projectPath', 'folder', 'path'
                $entry = [pscustomobject]@{
                    File    = $_
                    Account = $account.Name
                    Org     = $org.Name
                    Title   = $(Get-FirstValue $data 'title', 'name', 'summary', 'customTitle', 'displayName')
                    Folder  = $(if (-not $folder) { '' } elseif ($folder -match '\\scratch-workspaces\\') { '(no folder)' } else { Split-Path $folder -Leaf })
                    Updated = $_.LastWriteTime
                }
                if (-not $entry.Title) { $entry.Title = "Chat $($_.BaseName.Substring(6, [math]::Min(8, $_.BaseName.Length - 6)))" }
                # The same chat can sit under two accounts after an earlier copy. List it once.
                if (-not $found.ContainsKey($_.Name) -or $found[$_.Name].Updated -lt $entry.Updated) { $found[$_.Name] = $entry }
            }
        }
    }
    return @($found.Values | Sort-Object Updated -Descending)
}

<#
    .SYNOPSIS
        Finds the folder a profile's Claude Code chats are written to now.
    .DESCRIPTION
        The most recently written <account>\<organisation> folder under its session root,
        which belongs to the account signed in now.
    .PARAMETER Target
        A profile object.
    .OUTPUTS
        [System.IO.DirectoryInfo], or $null when the profile has no session folder yet.
#>
function Get-CodeSessionStore {
    param([Parameter(Mandatory)]$Target)
    $root = Get-CodeSessionRoot -TargetProfile $Target
    if (-not (Test-Path -LiteralPath $root)) { return $null }
    # A profile that has been signed in to more than one account keeps a folder for each;
    # the one written to most recently belongs to whoever is signed in now.
    return Get-ChildItem -LiteralPath $root -Directory | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory } |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

# Returns 'copied' or 'exists'.

<#
    .SYNOPSIS
        Copies one chat's session file into another profile's store.
    .DESCRIPTION
        JSON string values that equal the source account or organisation id are replaced
        with the target's. A file of the same name already there is left alone. Written as
        UTF-8 without a BOM.
    .PARAMETER Session
        A chat from Get-CodeSessions.
    .PARAMETER Store
        The target folder from Get-CodeSessionStore.
    .OUTPUTS
        'copied', or 'exists' when the target already has that chat.
#>
function Copy-CodeSession {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)]$Store)
    $dest = Join-Path $Store.FullName $Session.File.Name
    if (Test-Path -LiteralPath $dest) { return 'exists' }
    $targetAccount = Split-Path $Store.Parent.FullName -Leaf
    $targetOrg     = $Store.Name
    $text = [System.IO.File]::ReadAllText($Session.File.FullName)
    # If the file records which account and organisation it belongs to, swap in the
    # target's. Only whole JSON string values are replaced, so paths that merely contain
    # the same ids (scratch folders are named after them) are left alone.
    $text = $text.Replace("`"$($Session.Account)`"", "`"$targetAccount`"").Replace("`"$($Session.Org)`"", "`"$targetOrg`"")
    [System.IO.File]::WriteAllText($dest, $text, (New-Object System.Text.UTF8Encoding($false)))
    return 'copied'
}

# ------------------------------------------------------------------- layout --

<#
    .SYNOPSIS
        Moves profiles from %LOCALAPPDATA%\ClaudeProfiles\<id> to
        %LOCALAPPDATA%\ClaudeProfile-<id>.
    .DESCRIPTION
        Runs at start-up. Dot-folders, junctions and running profiles are skipped. An
        existing target is replaced only when it holds no files. After a move a junction is
        left at the old place, and on the Store build the profile's part of the package's
        LocalCache\Local moves along. A profile folder that could not move is logged to
        switcher-error.log and tried again on a later run; a running one is skipped without a
        log line and tried again too. A LocalCache part that could not move is logged but not
        retried, because the folder itself has moved and its old place is now a junction.
#>
function Move-LegacyProfileFolder {
    # Profiles used to live in %LOCALAPPDATA%\ClaudeProfiles\<id>, where Cowork's VM never
    # starts (see Get-ProfilePath). Each moves to its new place once. Same volume, so the
    # move is a rename: it happens whole or not at all. A running profile holds its files
    # open, so it stays put (Get-ProfilePath keeps finding it) and moves on a later start.
    # An existing target is never overwritten, unless it holds no files at all.
    if (-not (Test-Path -LiteralPath $script:ProfileRoot)) { return }
    $old = @(Get-ChildItem -LiteralPath $script:ProfileRoot -Directory -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('.') -and -not (Test-Junction $_.FullName) })
    if (-not $old) { return }
    $running = Get-RunningProfileMap
    foreach ($d in $old) {
        if ($running.ContainsKey($d.FullName.TrimEnd('\'))) { continue }
        $target = Join-Path $env:LOCALAPPDATA ($script:ProfileDirPrefix + $d.Name)
        # Not moving is safe (Get-ProfilePath keeps using the old folder) but worth a line in
        # the log: otherwise nobody learns why Cowork still fails in that profile.
        $why = $null
        if (Test-Path -LiteralPath $target) {
            if (@(Get-ChildItem -LiteralPath $target -Recurse -File -Force -ErrorAction SilentlyContinue).Count) {
                $why = 'the new folder already holds files'
            } else {
                try { Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop } catch { $why = "the empty new folder is in use: $($_.Exception.Message)" }
            }
        }
        if (-not $why) { try { Move-Item -LiteralPath $d.FullName -Destination $target -ErrorAction Stop } catch { $why = $_.Exception.Message } }
        if ($why) {
            try { Add-Content -LiteralPath $script:LogPath -Value ("[{0}] Left profile '{1}' in {2}, not moved to {3}: {4}" -f (Get-Date -Format 's'), $d.Name, $d.FullName, $target, $why) } catch { }
            continue
        }
        # Claude writes absolute paths into a profile, the working folder of a Code chat
        # started without a project among them. A junction at the old place keeps them
        # resolving. Cowork's VM service only looks at the new name, so it never sees it.
        try { New-Item -ItemType Junction -Path $d.FullName -Target $target -ErrorAction Stop | Out-Null }
        catch { try { Add-Content -LiteralPath $script:LogPath -Value ("[{0}] Moved profile '{1}' but could not leave a junction at {2}: {3}" -f (Get-Date -Format 's'), $d.Name, $d.FullName, $_.Exception.Message) } catch { } }
        # The Store build can keep part of a profile's files in the package's LocalCache,
        # under the same relative path (see Get-CodeSessionRoot). That part moves along.
        # Left behind, those files (Code sessions among them) no longer show in the profile.
        if ($script:ClaudeApp.Kind -eq 'Msix') {
            $cache = Join-Path (Get-PackageCachePath) 'Local'
            $from  = Join-Path $cache "ClaudeProfiles\$($d.Name)"
            $to    = Join-Path $cache ($script:ProfileDirPrefix + $d.Name)
            if (Test-Path -LiteralPath $from) {
                $why = if (Test-Path -LiteralPath $to) { 'that folder already exists' } else { $null }
                if (-not $why) { try { Move-Item -LiteralPath $from -Destination $to -ErrorAction Stop } catch { $why = $_.Exception.Message } }
                if ($why) {
                    try { Add-Content -LiteralPath $script:LogPath -Value ("[{0}] Left part of profile '{1}' in {2}, not moved to {3}: {4}" -f (Get-Date -Format 's'), $d.Name, $from, $to, $why) } catch { }
                }
            }
        }
    }
}

# Cheap when there is nothing to move: one directory listing. Not from the sign-in handler:
# Windows runs that for every claude:// link and it has to forward the link at once.
# -Status only reports, so it must not change anything either.
if (-not $PSBoundParameters.ContainsKey('HandleLink') -and -not $Status) {
    try { Move-LegacyProfileFolder } catch { }
}

# --------------------------------------------------------- sign-in routing --

<#
    Signing in from a browser ends with a claude:// link, and Windows has one handler per
    user for those, so without help every sign-in lands in Default. When the user turns
    routing on, this script becomes that handler (-HandleLink) and forwards each sign-in
    link to, in order:

      1. the profile launched while signed out, which is expecting the sign-in
      2. the one open profile that is signed out
      3. the open profile whose window was most recently in front
      4. Default, exactly as before

    Every other claude:// link goes to Default untouched.

    Two builds, two ways to become the handler:

      Installer  - HKCU\Software\Classes\claude. Claude rewrites that key every time it
                   starts, so the switcher takes it back whenever it notices.
      Store      - the package manifest declares claude://, and Windows prefers it over
                   that key. Only the user's choice in Settings > Default apps beats it,
                   and Windows protects that choice with a hash nothing else can write.
                   So the router is registered as an app the user can pick there, once.

    Original idea and router by Sukarth (Sukarth/Claude-Code-Desktop-Switcher).
#>

$script:LinkScheme        = 'claude'
$script:RouterProgId      = 'ClaudeProfileRouter.claude'
$script:RouterAppName     = 'ClaudeProfileRouter'
$script:RouterDisplayName = 'Claude Profile Router'
$script:RouterRegistry    = [pscustomobject]@{
    Classes    = 'HKCU:\Software\Classes'
    Capability = 'HKCU:\Software\ClaudeProfileSwitcher\Capabilities'
    AppList    = 'HKCU:\Software\RegisteredApplications'
}
$script:PendingSignInPath = Join-Path $script:SwitcherHome 'pending-sign-in.json'
$script:HandlerBackupPath = Join-Path $script:SwitcherHome 'claude-handler-backup.json'
# $script:RouterLogPath is set near the top, where a link arriving with other parameters is refused.

<#
    .SYNOPSIS
        Tells whether the user has turned sign-in routing on.
    .OUTPUTS
        [bool] $true only when the SignInRouting setting is exactly $true.
#>
function Test-SignInRoutingOn { return ((Get-Setting 'SignInRouting') -eq $true) }

<#
    .SYNOPSIS
        Appends a timestamped line to sign-in-router.log.
    .DESCRIPTION
        The log is deleted and started over once it passes 100 KB. Any failure is ignored.
        Callers never log a link itself.
    .PARAMETER Message
        The text to log.
#>
function Write-RouterLog {
    param([string]$Message)
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:RouterLogPath -Parent) | Out-Null
        # One line per sign-in, so this only grows large over years. Start over past 100 KB.
        if ((Test-Path -LiteralPath $script:RouterLogPath) -and (Get-Item -LiteralPath $script:RouterLogPath).Length -gt 100KB) {
            Remove-Item -LiteralPath $script:RouterLogPath -Force
        }
        Add-Content -LiteralPath $script:RouterLogPath -Value ('[{0}] {1}' -f (Get-Date -Format 's'), $Message)
    } catch { }
}

<#
    .SYNOPSIS
        Checks that a link is safe to put in Claude's command line.
    .DESCRIPTION
        Accepts only claude:// (case-sensitive) followed by characters RFC 3986 allows in a
        URI, at most 2048 characters in all, so no quote, backslash, space or control
        character gets through.
    .PARAMETER Link
        The untrusted link.
    .OUTPUTS
        [bool]
#>
function Test-SafeLink {
    # The link arrives from the browser through the shell, so it is untrusted, and it ends
    # up inside a command line for Claude.exe. Windows PowerShell 5.1 cannot pass an
    # argument vector (ProcessStartInfo.ArgumentList is .NET Core only) and its own
    # -ArgumentList array is joined without reliable quoting, so the link is validated
    # instead: claude:// followed only by characters RFC 3986 permits in a URI. That
    # excludes the quote, backslash, space and control characters an injection needs.
    # Anchored with \z, not $: in .NET $ also matches before a trailing newline.
    param([string]$Link)
    if ([string]::IsNullOrEmpty($Link) -or $Link.Length -gt 2048) { return $false }
    return ($Link -cmatch "^claude://[A-Za-z0-9._~:/?#\[\]@!\$&'()*+,;=%-]*\z")
}

<#
    .SYNOPSIS
        Tells whether a claude:// link is the end of a browser sign-in.
    .DESCRIPTION
        Matches claude://login/... and claude://claude.ai/sso-callback followed by /, ?, #
        or nothing.
    .PARAMETER Link
        The link to check.
    .OUTPUTS
        [bool]
#>
function Test-SignInLink {
    # Two shapes: claude://login/... on older builds, and claude://claude.ai/sso-callback?...
    # on current ones (Store 2.7032). The boundary after sso-callback keeps a link such as
    # claude://claude.ai/sso-callbackother from being taken for a sign-in.
    param([string]$Link)
    return ($Link -match '^claude://(login/|claude\.ai/sso-callback(?:[/?#]|\z))')
}

<#
    .SYNOPSIS
        Returns where Claude actually writes a profile's files.
    .DESCRIPTION
        On the Store build, for a profile other than Default whose folder is under
        %LOCALAPPDATA%, that is the redirected copy in the package's LocalCache\Local when
        it has a config.json. Otherwise it is the profile's own path.
    .PARAMETER Target
        A profile object; its Path and IsDefault are used.
    .OUTPUTS
        [string] the folder path.
#>
function Get-ProfileDataPath {
    # Where Claude actually writes a profile's files. On the Store build, writes under
    # %LOCALAPPDATA% are redirected into the package's LocalCache (see Get-CodeSessionRoot).
    param([Parameter(Mandatory)]$Target)
    $localPrefix = $env:LOCALAPPDATA.TrimEnd('\') + '\'
    if ($script:ClaudeApp.Kind -eq 'Msix' -and -not $Target.IsDefault -and
        $Target.Path.StartsWith($localPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $cache = Get-PackageCachePath
        $redirected = Join-Path (Join-Path $cache 'Local') $Target.Path.Substring($localPrefix.Length)
        if (Test-Path -LiteralPath (Join-Path $redirected 'config.json')) { return $redirected }
    }
    return $Target.Path
}

<#
    .SYNOPSIS
        Tells from a profile's config.json whether it is signed in.
    .DESCRIPTION
        Uses windowSizeWasSignedIn when present, otherwise whether oauth:tokenCacheV2 is
        longer than 100 characters. Only the key and the value's length are looked at.
    .PARAMETER Path
        The profile's data folder (see Get-ProfileDataPath).
    .OUTPUTS
        $true or $false; $null when there is no config.json or it cannot be read.
#>
function Test-ProfileSignedIn {
    # $true or $false, or $null when there is no config.json to read yet. Observed on a
    # real install: signing out flips windowSizeWasSignedIn to false and shrinks
    # oauth:tokenCacheV2 to a 44 character placeholder (about 1400 to 2200 signed in).
    # Only key presence and value length are looked at, never the token itself.
    param([Parameter(Mandatory)][string]$Path)
    $cfg = Join-Path $Path 'config.json'
    if (-not (Test-Path -LiteralPath $cfg)) { return $null }
    try {
        $json  = Get-Content -LiteralPath $cfg -Raw -ErrorAction Stop | ConvertFrom-Json
        $names = @($json.PSObject.Properties.Name)
        if ($names -contains 'windowSizeWasSignedIn') { return [bool]$json.windowSizeWasSignedIn }
        if ($names -contains 'oauth:tokenCacheV2') { return ([string]$json.'oauth:tokenCacheV2').Length -gt 100 }
        return $false
    } catch { return $null }
}

<#
    .SYNOPSIS
        Records that a profile is expecting the next sign-in.
    .DESCRIPTION
        Writes pending-sign-in.json with the profile id and an expiry time.
    .PARAMETER Id
        The profile id.
    .PARAMETER Minutes
        How long the marker stays valid. Default 15.
#>
function Set-PendingSignIn {
    param([Parameter(Mandatory)][string]$Id, [int]$Minutes = 15)
    New-Item -ItemType Directory -Force -Path (Split-Path $script:PendingSignInPath -Parent) | Out-Null
    @{ Profile = $Id; Expires = (Get-Date).AddMinutes($Minutes).ToString('o') } |
        ConvertTo-Json | Set-Content -LiteralPath $script:PendingSignInPath -Encoding UTF8
}

<#
    .SYNOPSIS
        Deletes the pending sign-in marker, if there is one.
#>
function Clear-PendingSignIn { Remove-Item -LiteralPath $script:PendingSignInPath -Force -ErrorAction SilentlyContinue }

<#
    .SYNOPSIS
        Returns the profile waiting for a sign-in, while its marker has not expired.
    .DESCRIPTION
        An expired or unreadable marker is deleted.
    .OUTPUTS
        [string] the profile id, or $null.
#>
function Get-PendingSignIn {
    if (-not (Test-Path -LiteralPath $script:PendingSignInPath)) { return $null }
    try {
        $marker = Get-Content -LiteralPath $script:PendingSignInPath -Raw | ConvertFrom-Json
        if ([datetime]$marker.Expires -lt (Get-Date)) { Clear-PendingSignIn; return $null }
        return [string]$marker.Profile
    } catch { Clear-PendingSignIn; return $null }
}

# Returns the profile a sign-in link belongs to and why, or $null to leave it to Default.

<#
    .SYNOPSIS
        Chooses the profile a sign-in link should go to.
    .DESCRIPTION
        In order: the pending profile, the only open profile that is signed out, then the
        open profile whose window was in front most recently. Default is never chosen here.
    .PARAMETER Profiles
        Profile objects with Id, IsDefault, Pid and SignedIn.
    .PARAMETER PendingId
        From Get-PendingSignIn.
    .PARAMETER FrontmostPid
        From Get-FrontmostPid; 0 for none.
    .OUTPUTS
        [pscustomobject] with Target and Reason, or $null to leave the link to Default.
#>
function Select-SignInTarget {
    param([object[]]$Profiles, [string]$PendingId, [int]$FrontmostPid)
    if ($PendingId) {
        $hit = @($Profiles | Where-Object { $_.Id -eq $PendingId -and -not $_.IsDefault }) | Select-Object -First 1
        if ($hit) { return [pscustomobject]@{ Target = $hit; Reason = 'launched while signed out' } }
    }
    $open = @($Profiles | Where-Object { $_.Pid -and -not $_.IsDefault })
    $signedOut = @($open | Where-Object { $_.SignedIn -eq $false })
    if ($signedOut.Count -eq 1) { return [pscustomobject]@{ Target = $signedOut[0]; Reason = 'the only open account that is signed out' } }
    if ($FrontmostPid) {
        $hit = @($open | Where-Object { $_.Pid -eq $FrontmostPid }) | Select-Object -First 1
        if ($hit) { return [pscustomobject]@{ Target = $hit; Reason = 'its window was used most recently' } }
    }
    return $null
}

<#
    .SYNOPSIS
        Finds which of the given processes owns the top-most visible window.
    .DESCRIPTION
        Walks top-level windows front to back (at most 10000) and stops at the first
        visible, unowned window with a title that belongs to one of the processes.
    .PARAMETER ProcessIds
        The processes to look for.
    .OUTPUTS
        [int] the process id, or 0 when none has such a window.
#>
function Get-FrontmostPid {
    # Top-level windows are enumerated front to back, so the first visible, unowned, titled
    # one belonging to these processes is the one used most recently. The browser is in
    # front while the sign-in completes, which is why the foreground window cannot be used.
    param([int[]]$ProcessIds)
    if (-not $ProcessIds) { return 0 }
    Initialize-Native
    $hwnd = [Native.WinApi]::GetTopWindow([IntPtr]::Zero)
    for ($i = 0; $i -lt 10000 -and $hwnd -ne [IntPtr]::Zero; $i++) {
        if ([Native.WinApi]::IsWindowVisible($hwnd) -and
            [Native.WinApi]::GetWindow($hwnd, 4) -eq [IntPtr]::Zero -and          # GW_OWNER
            [Native.WinApi]::GetWindowTextLength($hwnd) -gt 0) {
            $owner = [uint32]0
            [Native.WinApi]::GetWindowThreadProcessId($hwnd, [ref]$owner) | Out-Null
            if ($ProcessIds -contains [int]$owner) { return [int]$owner }
        }
        $hwnd = [Native.WinApi]::GetWindow($hwnd, 2)                                 # GW_HWNDNEXT
    }
    return 0
}

<#
    .SYNOPSIS
        Starts Claude with a claude:// link, in a given profile or in Default.
    .DESCRIPTION
        If the profile is already open, Electron hands the link to its window. The link must
        already have passed Test-SafeLink. The started process is kept in
        $script:LaunchedProcess.
    .PARAMETER Link
        The link to open.
    .PARAMETER Target
        A profile object; $null or Default uses Claude's own folder.
#>
function Start-ClaudeWithLink {
    # Only ever called with a link Test-SafeLink accepted, because it is embedded in a
    # command line. If the profile is already open, Electron's single instance lock hands
    # the link to that window instead of starting a second copy.
    param([Parameter(Mandatory)][string]$Link, $Target)
    if (-not (Test-Path -LiteralPath $script:ClaudeExe)) { Update-ClaudeInstall }
    $id = $(if ($Target) { $Target.Id } else { $script:DefaultName })
    $argLine = Get-LaunchArgLine -Id $id -Path $(if ($Target -and -not $Target.IsDefault) { $Target.Path } else { '' }) -Link $Link
    # Kept so a window started this way can be given the account's taskbar identity.
    $script:LaunchedProcess = Start-ClaudeProcess -Id $id -ArgLine $argLine
}

# Where a claude:// link that is not a sign-in goes while routing is on: the account the
# OpenLinksIn setting names, or Default ($null) when it is unset or no longer exists.

<#
    .SYNOPSIS
        Returns the profile that claude:// links other than sign-ins open in.
    .DESCRIPTION
        Read from the OpenLinksIn setting.
    .OUTPUTS
        A profile object, or $null for Default (unset, set to Default, or naming a profile
        that no longer exists).
#>
function Get-OtherLinkTarget {
    $id = [string](Get-Setting 'OpenLinksIn')
    if (-not $id -or $id -eq $script:DefaultName) { return $null }
    $target = Resolve-ClaudeProfile -Name $id -SkipStatus
    if ($target -and $target.IsDefault) { return $null }
    return $target
}

# After a link started an account's Claude: gives the new window the account's taskbar
# identity, as -Launch does. Over almost at once when the window is already tagged, or
# when the launch was handed to a copy that was already open.

<#
    .SYNOPSIS
        Waits until a window started from a link carries its profile's taskbar identity.
    .DESCRIPTION
        Polls Step-IdentityWatch every 150 ms for $script:LaunchedProcess. Returns at once
        for Default or when nothing was launched; errors are ignored.
    .PARAMETER Target
        The profile the link was opened in.
#>
function Wait-LaunchedIdentity {
    param([Parameter(Mandatory)]$Target)
    if ($Target.IsDefault -or -not $script:LaunchedProcess) { return }
    try {
        $watch = New-IdentityWatch -Target $Target -Process $script:LaunchedProcess
        while (-not (Step-IdentityWatch -Watch $watch)) { Start-Sleep -Milliseconds 150 }
    } catch { }
}

<#
    .SYNOPSIS
        Returns the registry command line that runs this script with -HandleLink "%1".
    .DESCRIPTION
        Built from the same launcher as the shortcuts.
    .OUTPUTS
        [string] the quoted executable followed by its arguments.
#>
function Get-RouterCommand {
    # Same launcher as the shortcuts.
    $cmd = Get-LauncherCommand -ScriptArgs '-HandleLink "%1"'
    return "`"$($cmd.Execute)`" $($cmd.Argument)"
}

<#
    .SYNOPSIS
        Reads a registry key's default value.
    .PARAMETER Key
        A PowerShell registry path, such as HKCU:\Software\Classes\claude.
    .OUTPUTS
        [string] the value; empty when the key or value is missing.
#>
function Get-RegistryDefault {
    param([Parameter(Mandatory)][string]$Key)
    return [string](Get-ItemProperty -LiteralPath $Key -ErrorAction SilentlyContinue).'(default)'
}

<#
    .SYNOPSIS
        Sets one registry value, creating the key only when it is missing.
    .DESCRIPTION
        An existing key is never recreated, so its other values and subkeys survive.
    .PARAMETER Key
        A PowerShell registry path.
    .PARAMETER Name
        The value name; '(default)' for the default value.
    .PARAMETER Value
        The string to store.
#>
function Set-RegistryValue {
    # Creates the key only when missing: New-Item -Force on an existing registry key
    # replaces it, and that would wipe whatever else lives there.
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Name, [string]$Value)
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    Set-ItemProperty -LiteralPath $Key -Name $Name -Value $Value
}

<#
    .SYNOPSIS
        Returns the registry paths sign-in routing uses.
    .OUTPUTS
        [pscustomobject] with Scheme, SchemeCommand, ProgId, ProgIdCommand, Capability,
        AppList and CapabilityRef (the capability path relative to HKCU).
#>
function Get-RouterRegistryPath {
    $reg = $script:RouterRegistry
    return [pscustomobject]@{
        Scheme        = "$($reg.Classes)\$($script:LinkScheme)"
        SchemeCommand = "$($reg.Classes)\$($script:LinkScheme)\shell\open\command"
        ProgId        = "$($reg.Classes)\$($script:RouterProgId)"
        ProgIdCommand = "$($reg.Classes)\$($script:RouterProgId)\shell\open\command"
        Capability    = $reg.Capability
        AppList       = $reg.AppList
        # RegisteredApplications holds the capability path relative to the hive.
        CapabilityRef = ($reg.Capability -replace '^HKCU:\\', '')
    }
}

<#
    .SYNOPSIS
        Tells whether both claude:// commands, the scheme's and the router ProgID's, run the
        current copy of this script.
    .DESCRIPTION
        Becomes false when Claude rewrites its key on start, or after -Install moves the
        script.
    .OUTPUTS
        [bool]
#>
function Test-RouterRegistered {
    # Both entries, pointing at the current copy of this script. Claude rewrites the first
    # on every start; -Install moves the script. Either makes this false.
    $keys = Get-RouterRegistryPath
    $want = Get-RouterCommand
    return ((Get-RegistryDefault $keys.SchemeCommand) -eq $want -and (Get-RegistryDefault $keys.ProgIdCommand) -eq $want)
}

<#
    .SYNOPSIS
        Makes this script the handler for claude:// links for the current user.
    .DESCRIPTION
        The first time, Claude's own command and the claude key's default and URL Protocol
        values are saved to claude-handler-backup.json (a -HandleLink command is never
        saved). Then HKCU\Software\Classes\claude is pointed at the router command, and the
        ClaudeProfileRouter.claude ProgID is registered with capabilities under
        RegisteredApplications, so it can be picked in Settings > Default apps.
#>
function Register-SignInRouter {
    $keys = Get-RouterRegistryPath
    $cmd  = Get-RouterCommand
    # Whatever Claude registered is saved once, before the first change, so -Revert can
    # put it back exactly. A command of ours is never saved as the original. The claude
    # key itself is saved too, with the two values registration sets (null when absent):
    # the Store build can leave a bare key behind, with no command and only some of them.
    if (-not (Test-Path -LiteralPath $script:HandlerBackupPath)) {
        $existing = Get-RegistryDefault $keys.SchemeCommand
        if ($existing -notlike '* -HandleLink *') {
            $values = Get-ItemProperty -LiteralPath $keys.Scheme -ErrorAction SilentlyContinue
            $names  = @(if ($values) { $values.PSObject.Properties.Name })
            New-Item -ItemType Directory -Force -Path (Split-Path $script:HandlerBackupPath -Parent) | Out-Null
            @{
                Command     = $existing
                KeyExisted  = (Test-Path -LiteralPath $keys.Scheme)
                Description = $(if ($names -contains '(default)') { [string]$values.'(default)' } else { $null })
                UrlProtocol = $(if ($names -contains 'URL Protocol') { [string]$values.'URL Protocol' } else { $null })
            } | ConvertTo-Json | Set-Content -LiteralPath $script:HandlerBackupPath -Encoding UTF8
        }
    }
    Set-RegistryValue $keys.Scheme '(default)' "URL:$($script:LinkScheme)"
    Set-RegistryValue $keys.Scheme 'URL Protocol' ''
    Set-RegistryValue $keys.SchemeCommand '(default)' $cmd

    # The same command under a ProgID of our own, declared as an app that handles
    # claude://, which is what lets the user pick it in Settings > Default apps.
    Set-RegistryValue $keys.ProgId '(default)' "URL:$($script:LinkScheme)"
    Set-RegistryValue $keys.ProgId 'URL Protocol' ''
    Set-RegistryValue $keys.ProgIdCommand '(default)' $cmd
    Set-RegistryValue "$($keys.ProgId)\Application" 'ApplicationName' $script:RouterDisplayName
    Set-RegistryValue $keys.Capability 'ApplicationName' $script:RouterDisplayName
    Set-RegistryValue $keys.Capability 'ApplicationDescription' 'Sends each Claude sign-in to the account that asked for it'
    Set-RegistryValue "$($keys.Capability)\URLAssociations" $script:LinkScheme $script:RouterProgId
    Set-RegistryValue $keys.AppList $script:RouterAppName $keys.CapabilityRef
}

<#
    .SYNOPSIS
        Asks the shell which ProgID really handles claude:// links.
    .DESCRIPTION
        Uses AssocQueryString, which knows whether the user's choice is valid, instead of
        reading UserChoice.
    .OUTPUTS
        [string] the ProgID, or $null when the query fails.
#>
function Get-LinkHandlerProgId {
    # The ProgID Windows will really use for claude:// links. Asked of the shell rather than
    # read from UserChoice: Windows ignores a choice whose protecting hash does not verify,
    # and only the shell knows whether it does.
    Initialize-Native
    $size   = [uint32]260
    $result = New-Object System.Text.StringBuilder 260
    $hr = [Native.WinApi]::AssocQueryString(0x1000, 20, $script:LinkScheme, $null, $result, [ref]$size)   # ASSOCF_IS_PROTOCOL, ASSOCSTR_PROGID
    if ($hr -ne 0) { return $null }
    return $result.ToString()
}

<#
    .SYNOPSIS
        Tells whether claude:// links actually reach the router.
    .DESCRIPTION
        True when the shell names the router ProgID, or, on the installer build with no
        other handler chosen, when the Classes key points at the router.
    .OUTPUTS
        [bool]
#>
function Test-RouterChosen {
    # Whether claude:// links reach the router at all.
    $progId = Get-LinkHandlerProgId
    if ($progId -eq $script:RouterProgId) { return $true }
    # The installer build has no manifest claim, so with no choice made the links follow
    # the Classes key, which is ours while routing is on.
    if ($script:ClaudeApp.Kind -ne 'Msix' -and (-not $progId -or $progId -eq $script:LinkScheme)) {
        return (Test-RouterRegistered)
    }
    return $false
}

<#
    .SYNOPSIS
        Undoes Register-SignInRouter and puts Claude's handler back.
    .DESCRIPTION
        Restores the saved command, or removes the -HandleLink command (the whole key when
        the backup says the switcher created it), restores the key's own two values from the
        backup and deletes the backup. While the router is still the user's choice in
        Settings > Default apps its ProgID and capabilities are kept, because removing them
        would leave claude:// with no handler; otherwise they are removed too.
    .OUTPUTS
        A list of strings, one per thing done.
#>
function Unregister-SignInRouter {
    # Returns one line per thing done, for -Revert and the tray to report.
    $keys = Get-RouterRegistryPath
    $done = New-Object System.Collections.Generic.List[string]
    $backup = $null
    if (Test-Path -LiteralPath $script:HandlerBackupPath) {
        try { $backup = Get-Content -LiteralPath $script:HandlerBackupPath -Raw | ConvertFrom-Json } catch { }
    }
    if ($backup -and $backup.Command) {
        Set-RegistryValue $keys.SchemeCommand '(default)' $backup.Command
        $done.Add('put back the claude:// handler Claude had registered')
    } elseif ((Get-RegistryDefault $keys.SchemeCommand) -like '* -HandleLink *') {
        # No command of Claude's to put back. Remove the whole key only when the backup
        # says we created it; otherwise (or without a backup) keep the key and take out
        # just the command we added.
        if ($backup -and $backup.PSObject.Properties.Name -contains 'KeyExisted' -and -not $backup.KeyExisted) {
            Remove-Item -LiteralPath $keys.Scheme -Recurse -Force
        } else {
            Remove-Item -LiteralPath $keys.SchemeCommand -Recurse -Force
            foreach ($k in "$($keys.Scheme)\shell\open", "$($keys.Scheme)\shell") {
                if ((Test-Path -LiteralPath $k) -and -not (Get-ChildItem -LiteralPath $k) -and -not (Get-Item -LiteralPath $k).Property) {
                    Remove-Item -LiteralPath $k -Force
                }
            }
        }
        $done.Add('removed our claude:// handler; Claude registers its own the next time it starts')
    }
    # A key that was there before gets its own two values back, including their absence.
    if ($backup -and $backup.KeyExisted -and (Test-Path -LiteralPath $keys.Scheme)) {
        foreach ($pair in @(@('(default)', 'Description'), @('URL Protocol', 'UrlProtocol'))) {
            if ($backup.PSObject.Properties.Name -notcontains $pair[1]) { continue }   # a backup from before this was saved
            $value = $backup.($pair[1])
            if ($null -ne $value) { Set-ItemProperty -LiteralPath $keys.Scheme -Name $pair[0] -Value $value; continue }
            # Through .NET: Remove-ItemProperty cannot delete the default value, whose real
            # name is empty; '(default)' is only how PowerShell displays it.
            $sub = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey(($keys.Scheme -replace '^HKCU:\\', ''), $true)
            if ($sub) {
                try { $sub.DeleteValue($(if ($pair[0] -eq '(default)') { '' } else { $pair[0] }), $false) } finally { $sub.Close() }
            }
        }
    }
    if (Test-Path -LiteralPath $script:HandlerBackupPath) { Remove-Item -LiteralPath $script:HandlerBackupPath -Force }

    if ((Get-LinkHandlerProgId) -eq $script:RouterProgId) {
        # Picked in Settings > Default apps, and only Settings can change that. Deleting the
        # ProgID would leave claude:// pointing at nothing, so it stays. With routing off,
        # -HandleLink passes every link straight to Default, and the next -Revert after
        # Claude is picked again removes the rest.
        $done.Add("kept '$($script:RouterDisplayName)': it is still your choice for claude:// links in Settings > Default apps. Links go straight to Default until you pick Claude there, then run -Revert again to remove it")
        return $done
    }
    $removed = $false
    if (Test-Path -LiteralPath $keys.ProgId) { Remove-Item -LiteralPath $keys.ProgId -Recurse -Force; $removed = $true }
    if (Test-Path -LiteralPath $keys.Capability) {
        Remove-Item -LiteralPath $keys.Capability -Recurse -Force; $removed = $true
        $parent = Split-Path $keys.Capability -Parent
        if ((Test-Path -LiteralPath $parent) -and -not (Get-ChildItem -LiteralPath $parent) -and
            -not (Get-Item -LiteralPath $parent).Property) {
            Remove-Item -LiteralPath $parent -Force
        }
    }
    if ((Get-ItemProperty -LiteralPath $keys.AppList -ErrorAction SilentlyContinue).$($script:RouterAppName)) {
        Remove-ItemProperty -LiteralPath $keys.AppList -Name $script:RouterAppName; $removed = $true
    }
    if ($removed) { $done.Add("removed '$($script:RouterDisplayName)' from the apps Windows offers for claude:// links") }
    return $done
}

<#
    .SYNOPSIS
        Describes the sign-in routing state in one line, for -Status and -Doctor.
    .OUTPUTS
        [string] 'off', or what is on and what is still missing.
#>
function Get-RouterStateText {
    if (-not (Test-SignInRoutingOn)) { return 'off' }
    if (-not (Test-RouterRegistered)) { return 'on, but Claude has the claude:// handler back (taken again at the next launch)' }
    if (-not (Test-RouterChosen)) { return "on, waiting for one step: Settings > Default apps > $($script:RouterDisplayName) > set it for CLAUDE" }
    return 'on: sign-ins go to the account that asked'
}

<#
    .SYNOPSIS
        Opens Settings > Default apps at the router's page.
    .DESCRIPTION
        Windows versions that do not know the registeredAppUser parameter open the Default
        apps list instead.
#>
function Open-RouterDefaultAppsPage {
    # Opens straight at the router's page on Windows 11 with the 2023-04 update or later,
    # and at the Default apps list everywhere else.
    Start-Process ('ms-settings:defaultapps?registeredAppUser=' + [uri]::EscapeDataString($script:RouterAppName))
}

# Returns $true when sign-ins now reach the router, $false while the Store build still
# needs the user's pick in Settings.

<#
    .SYNOPSIS
        Turns sign-in routing on.
    .DESCRIPTION
        Registers the router, saves SignInRouting as true and logs it.
    .OUTPUTS
        [bool] $true when links reach the router now; $false while the Store build still
        needs the user's pick in Settings.
#>
function Enable-SignInRouting {
    Register-SignInRouter
    Set-Setting 'SignInRouting' $true
    Write-RouterLog 'Sign-in routing turned on.'
    return (Test-RouterChosen)
}

<#
    .SYNOPSIS
        Turns sign-in routing off and puts Claude's claude:// handler back.
    .DESCRIPTION
        Saves SignInRouting as false, clears any pending sign-in, logs it, then runs
        Unregister-SignInRouter.
    .OUTPUTS
        The lines from Unregister-SignInRouter.
#>
function Disable-SignInRouting {
    Set-Setting 'SignInRouting' $false
    Clear-PendingSignIn
    Write-RouterLog 'Sign-in routing turned off.'
    # Passed straight through: capturing and returning nothing would hand callers a $null
    # that @() counts as one item.
    Unregister-SignInRouter
}

<#
    .SYNOPSIS
        Prepares sign-in routing as a profile launches.
    .DESCRIPTION
        A profile other than Default that is not known to be signed in is recorded as
        expecting the next sign-in. The router is registered again when Claude has taken the
        handler back.
    .PARAMETER Id
        The profile id being launched.
#>
function Update-SignInRouting {
    # Called as a profile launches while routing is on. A profile that is not signed in
    # yet is about to be, so its sign-in is the one to expect.
    param([Parameter(Mandatory)][string]$Id)
    $target = [pscustomobject]@{ Id = $Id; Path = (Get-ProfilePath -Id $Id); IsDefault = ($Id -eq $script:DefaultName) }
    if (-not $target.IsDefault -and (Test-ProfileSignedIn -Path (Get-ProfileDataPath -Target $target)) -ne $true) {
        Set-PendingSignIn -Id $Id
    }
    if (-not (Test-RouterRegistered)) { Register-SignInRouter }
}

<#
    .SYNOPSIS
        Stays for a while after a launch to take the claude:// handler back.
    .DESCRIPTION
        Checks once a second and registers the router again whenever Claude has rewritten
        the key. Used by shortcut launches, which have no tray timer to do it.
    .PARAMETER Seconds
        How long to keep checking. Default 20.
#>
function Wait-RouterRetake {
    # Claude rewrites the claude:// key a few seconds into starting. Shortcuts run without
    # the tray's timer, so the launching process stays a little while to take it back.
    param([int]$Seconds = 20)
    $until = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $until) {
        Start-Sleep -Seconds 1
        if (-not (Test-RouterRegistered)) {
            try { Register-SignInRouter; Write-RouterLog 'Took the claude:// handler back after Claude started.' } catch { }
        }
    }
}

function Request-SignInRouting {
    # Asked once, the first time an account is added, because it changes a Windows setting
    # outside the switcher's own folder. The answer is remembered either way; -Again asks
    # regardless, for turning it on later from the tray.
    param($Owner, [switch]$Again)
    if (-not $Again -and $null -ne (Get-Setting 'SignInRouting')) { return }
    Add-Type -AssemblyName System.Windows.Forms
    $text = "Send browser sign-ins to the account that asked for them?`n`n" +
            "Signing in to Claude finishes with a claude:// link, and Windows sends all of those to your original account. " +
            "With this on, the switcher handles those links and passes each sign-in to the new account instead. Other links still go to your original account.`n`n" +
            "This changes which program Windows uses for claude:// links. The original is saved, and turning it off from the tray menu (or -Revert) puts it back."
    $answer = $(if ($Owner) { [System.Windows.Forms.MessageBox]::Show($Owner, $text, 'Sign-in routing', 'YesNo', 'Question') }
                else        { [System.Windows.Forms.MessageBox]::Show($text, 'Sign-in routing', 'YesNo', 'Question') })
    if ($answer -ne 'Yes') { Set-Setting 'SignInRouting' $false; return }
    if (-not (Enable-SignInRouting)) { Show-RouterPickHint -Owner $Owner }
}

function Show-RouterPickHint {
    param($Owner)
    Add-Type -AssemblyName System.Windows.Forms
    $text = "One more step, which only you can do: Windows lets the Store version of Claude keep claude:// links unless you choose otherwise.`n`n" +
            "In the Settings page that opens next, set CLAUDE to '$($script:RouterDisplayName)', then sign in."
    if ($Owner) { [System.Windows.Forms.MessageBox]::Show($Owner, $text, 'Sign-in routing', 'OK', 'Information') | Out-Null }
    else        { [System.Windows.Forms.MessageBox]::Show($text, 'Sign-in routing', 'OK', 'Information') | Out-Null }
    Open-RouterDefaultAppsPage
}

<#
    .SYNOPSIS
        Handles one claude:// link from Windows (-HandleLink).
    .DESCRIPTION
        A link that fails Test-SafeLink is refused. With routing off the link goes to
        Default. Other links than sign-ins go to the OpenLinksIn profile, or Default. A
        sign-in goes to the profile Select-SignInTarget picks, or Default, and the pending
        marker is cleared. When anything fails the link goes to Default, and a sign-in's
        marker is still cleared. After a sign-in, or a link meant for the OpenLinksIn
        profile, whether it got there or fell back to Default, it waits 4 seconds and takes
        the claude:// handler back if Claude has replaced it.
    .PARAMETER Link
        The link as Windows passed it; untrusted.
#>
function Invoke-SignInRouter {
    # Not Mandatory: an empty link must reach Test-SafeLink and be refused quietly, not
    # stop at parameter binding with an error dialog.
    param([string]$Link)
    if (-not (Test-SafeLink -Link $Link)) {
        # Refused rather than passed on: a link that fails is malformed or an attempt to
        # smuggle extra arguments. Never logged, because a sign-in link carries a code.
        Write-RouterLog 'Refused a claude:// link that failed validation.'
        return
    }
    if (-not (Test-SignInRoutingOn)) {
        Start-ClaudeWithLink -Link $Link
        Write-RouterLog 'Routing is off; passed a link to Default.'
        return
    }
    if (-not (Test-SignInLink -Link $Link)) {
        # Not a sign-in: the account OpenLinksIn names, otherwise Default as before.
        $other = $null
        try { $other = Get-OtherLinkTarget } catch { }
        if (-not $other) {
            Start-ClaudeWithLink -Link $Link
            Write-RouterLog 'Not a sign-in link; passed to Default.'
            return
        }
        try {
            Start-ClaudeWithLink -Link $Link -Target $other
            Write-RouterLog "Not a sign-in link; opened in '$($other.Name)' (OpenLinksIn)."
            Wait-LaunchedIdentity -Target $other
        } catch {
            Write-RouterLog "Could not open a link in '$($other.Name)', passed to Default: $($_.Exception.Message)"
            Start-ClaudeWithLink -Link $Link
        }
    } else {
        try {
            $profiles = @(Get-ProfileList | ForEach-Object {
                $signedIn = $(if ($_.Pid -and -not $_.IsDefault) { Test-ProfileSignedIn -Path (Get-ProfileDataPath -Target $_) } else { $null })
                $_ | Add-Member -NotePropertyName SignedIn -NotePropertyValue $signedIn -PassThru
            })
            $front = Get-FrontmostPid -ProcessIds @($profiles | Where-Object { $_.Pid } | ForEach-Object { [int]$_.Pid })
            $pick  = Select-SignInTarget -Profiles $profiles -PendingId (Get-PendingSignIn) -FrontmostPid $front
            if ($pick) {
                Start-ClaudeWithLink -Link $Link -Target $pick.Target
                Write-RouterLog "Sign-in sent to '$($pick.Target.Name)' ($($pick.Reason))."
            } else {
                Start-ClaudeWithLink -Link $Link
                Write-RouterLog 'Sign-in sent to Default (no other account was waiting for one).'
            }
            Clear-PendingSignIn
        } catch {
            # Losing the sign-in would be worse than sending it to the wrong account.
            Write-RouterLog "Routing failed, sign-in passed to Default: $($_.Exception.Message)"
            Start-ClaudeWithLink -Link $Link
            # This sign-in is used up either way: a marker left behind would send the next
            # one to an account that is no longer waiting. And Claude may still take the
            # handler back as it starts, so the retake below runs on this path too.
            try { Clear-PendingSignIn } catch { }
        }
    }
    # Claude may rewrite the claude:// key as the account starts; take it back so the next
    # link is routed too.
    Start-Sleep -Seconds 4
    try { if (-not (Test-RouterRegistered)) { Register-SignInRouter } } catch { }
}

# ------------------------------------------------------------ console modes --

if ($PSBoundParameters.ContainsKey('HandleLink')) {
    # Windows runs this for every claude:// link once routing is on. The link is untrusted:
    # anything that rode along with it (-Revert, -ClaudePath, a stray positional argument)
    # was refused at the top, before any parameter was acted on (Test-HandleLinkAlone). An
    # empty link is refused by the router, never the window.
    Invoke-SignInRouter -Link $HandleLink
    return
}

if ($PSBoundParameters.ContainsKey('OpenLink')) {
    # Typed by the user, unlike -HandleLink, but it ends up in Claude's command line all
    # the same, so it passes the same check.
    if (-not (Test-SafeLink -Link $OpenLink)) {
        throw 'That is not a link the switcher can open: it must be claude:// followed by ordinary URL characters, up to 2048 of them.'
    }
    $target = $null
    if ($Account) {
        $target = Resolve-ClaudeProfile -Name $Account -SkipStatus
        if (-not $target) {
            $known = (Get-ProfileList -SkipStatus | ForEach-Object { $_.Name }) -join ', '
            throw "There is no Claude profile called '$Account'.`r`n`r`nProfiles: $known"
        }
        if ($target.IsDefault) { $target = $null }
    } else {
        $target = Get-OtherLinkTarget
    }
    Start-ClaudeWithLink -Link $OpenLink -Target $target
    "Opened the link in '$(if ($target) { $target.Name } else { $script:DefaultName })'."
    if ($target) {
        Wait-LaunchedIdentity -Target $target
        if (Test-SignInRoutingOn) { Wait-RouterRetake }
    }
    return
}

if ($PSBoundParameters.ContainsKey('OpenLinksIn')) {
    if (-not $OpenLinksIn -or $OpenLinksIn -eq $script:DefaultName) {
        Set-Setting 'OpenLinksIn' $null
        'claude:// links that are not sign-ins open in Default again.'
        return
    }
    $target = Resolve-ClaudeProfile -Name $OpenLinksIn -SkipStatus
    if (-not $target) {
        $known = (Get-ProfileList -SkipStatus | ForEach-Object { $_.Name }) -join ', '
        throw "There is no Claude profile called '$OpenLinksIn'.`r`n`r`nProfiles: $known"
    }
    Set-Setting 'OpenLinksIn' $target.Id
    "claude:// links that are not sign-ins now open in '$($target.Name)'."
    if (-not (Test-SignInRoutingOn)) {
        'That takes effect once sign-in routing is on (-RouteSignIns): routing is what brings those links to the switcher.'
    } elseif (-not (Test-RouterChosen)) {
        "One step is still to do before links reach the switcher: $(Get-RouterStateText)"
    }
    return
}

if ($Status) {
    $backup = $(if (Test-Path -LiteralPath $script:HandlerBackupPath) { $script:HandlerBackupPath } else { 'none' })
    "Sign-in routing:  $(Get-RouterStateText)"
    "Handler backup:   $backup"
    "Pending sign-in:  $(if ($p = Get-PendingSignIn) { $p } else { 'none' })"
    "Other links:      $(if ($o = Get-OtherLinkTarget) { "open in '$($o.Name)'" } else { 'open in Default' })"
    # Names collected one by one: .Name on an empty result is one $null, which @() counts,
    # so 'none' was never printed.
    $kept = Get-KeptProfiles
    $keptNames = @(Get-ProfileList -SkipStatus | Where-Object { $kept[$_.Id] } | ForEach-Object { $_.Name })
    "Kept running:     $(if ($keptNames.Count) { $keptNames -join ', ' } else { 'none' }); watchdog task $(if (Test-WatchdogInstalled) { 'installed' } else { 'not installed' })"
    "Router log:       $($script:RouterLogPath)"
    ''
    'Open accounts:'
    foreach ($p in @(Get-ProfileList | Where-Object { $_.Pid })) {
        $signedIn = Test-ProfileSignedIn -Path (Get-ProfileDataPath -Target $p)
        $state = $(if ($signedIn) { 'signed in' } elseif ($signedIn -eq $false) { 'signed out' } else { 'unknown' })
        '  {0,-24} pid {1,-7} {2}' -f $p.Name, $p.Pid, $state
    }
    return
}

if ($Revert) {
    $done = @(Disable-SignInRouting)
    if ($done.Count) { $done } else { 'Nothing to put back: sign-in routing had not changed anything.' }
    return
}

if ($RouteSignIns) {
    if (Enable-SignInRouting) {
        'Sign-in routing is on. Browser sign-ins now go to the account that asked for them.'
    } else {
        'Sign-in routing is on, with one step left that only you can do. In the Settings page'
        "that just opened, set CLAUDE to '$($script:RouterDisplayName)'. Check with -Status."
        Open-RouterDefaultAppsPage
    }
    return
}

if ($Install) {
    Install-Switcher
    # Land on the switcher itself, which is where the next step (adding an account) is.
    Start-SwitcherWindow
    return
}

if ($AddAccount) {
    Request-SignInRouting
    $created = Add-ClaudeAccount
    "Added '$($created.Name)'. Sign in with the other account in the Claude window that just opened."
    try {
        $watch = New-IdentityWatch -Target $created -Process $script:LaunchedProcess
        while (-not (Step-IdentityWatch -Watch $watch)) { Start-Sleep -Milliseconds 150 }
    } catch { }
    if (Test-SignInRoutingOn) { Wait-RouterRetake }
    return
}

# A name typed on the command line. -Launch used to create a fresh, empty profile for a
# typo, so a misspelling quietly became a new account; now it is an error that lists them.

<#
    .SYNOPSIS
        Finds a profile named on the command line, or throws an error listing the ones there
        are.
    .PARAMETER Name
        An id or display name.
    .OUTPUTS
        The profile object.
#>
function Resolve-ProfileOrThrow {
    param([Parameter(Mandatory)][string]$Name)
    $target = Resolve-ClaudeProfile -Name $Name -SkipStatus
    if ($target) { return $target }
    $known = (Get-ProfileList -SkipStatus | ForEach-Object { $_.Name }) -join ', '
    throw "There is no Claude profile called '$Name'.`r`n`r`nProfiles: $known"
}

# -Launch and -Restart: start the account, give its window the taskbar identity (which
# has to be set before the window is shown), and take the claude:// handler back if
# routing is on. Returns what Start-ClaudeProfile did.

<#
    .SYNOPSIS
        Starts a profile for -Launch, -Restart and the watchdog, and gives its window the
        taskbar identity.
    .DESCRIPTION
        After Start-ClaudeProfile, a newly started profile other than Default is watched
        until its window is tagged (up to about 25 seconds). When sign-in routing is on, the
        process then stays 20 seconds more to take the claude:// handler back.
    .PARAMETER Target
        The profile object.
    .PARAMETER Minimized
        Passed on to Start-ClaudeProfile.
    .OUTPUTS
        'focused' or 'started', from Start-ClaudeProfile.
#>
function Start-ProfileFromConsole {
    param([Parameter(Mandatory)]$Target, [switch]$Minimized)
    $how = Start-ClaudeProfile -Id $Target.Id -Minimized:$Minimized
    if ($how -eq 'started' -and -not $Target.IsDefault) {
        try {
            $watch = New-IdentityWatch -Target $Target -Process $script:LaunchedProcess
            while (-not (Step-IdentityWatch -Watch $watch)) { Start-Sleep -Milliseconds 150 }
        } catch { }
        if (Test-SignInRoutingOn) { Wait-RouterRetake }
    }
    return $how
}

if ($Launch) {
    Start-ProfileFromConsole -Target (Resolve-ProfileOrThrow -Name $Launch) | Out-Null
    return
}

if ($Close) {
    $target = Resolve-ProfileOrThrow -Name $Close
    if ((Stop-ClaudeProfile -Id $target.Id) -eq 'closed') { "Closed '$($target.Name)'." } else { "'$($target.Name)' was not open." }
    return
}

if ($Restart) {
    $target = Resolve-ProfileOrThrow -Name $Restart
    $was = Stop-ClaudeProfile -Id $target.Id
    Start-ProfileFromConsole -Target $target | Out-Null
    $(if ($was -eq 'closed') { "Restarted '$($target.Name)'." } else { "'$($target.Name)' was not open; opened it." })
    return
}

if ($Watch) {
    $reopened = @(Invoke-Watchdog)
    if ($reopened.Count) { "Reopened: $($reopened -join ', ')" }
    return
}

if ($KeepRunning) {
    $target = Resolve-ProfileOrThrow -Name $KeepRunning
    Set-ProfileMapEntry -Setting 'KeepRunning' -Id $target.Id -Value $true
    Sync-Watchdog
    "'$($target.Name)' is kept running: a Claude update, a logoff or a restart that closes it is undone within two minutes. Closing it yourself leaves it closed."
    return
}

if ($StopKeeping) {
    $target = Resolve-ProfileOrThrow -Name $StopKeeping
    Set-ProfileMapEntry -Setting 'KeepRunning' -Id $target.Id -Value $null
    Sync-Watchdog
    "'$($target.Name)' is no longer kept running." + $(if (-not (Get-KeptProfiles).Count) { ' The watchdog task was removed.' } else { '' })
    return
}

if ($InstallWatchdog) {
    Install-Watchdog
    "Created the task '$($script:WatchdogTaskName)'. It reopens the accounts marked with -KeepRunning."
    return
}

if ($RemoveWatchdog) {
    Remove-Watchdog
    "Removed the task '$($script:WatchdogTaskName)'. Kept-running choices stay in settings.json for when it is created again."
    return
}

if ($ShortcutStyle) {
    if ($script:ShortcutStyles -notcontains $ShortcutStyle) { throw "Unknown style '$ShortcutStyle'. Use one of: $($script:ShortcutStyles -join ', ')." }
    Set-Setting 'ShortcutStyle' $ShortcutStyle
    # Everything built from the launcher is made again: shortcuts, the handler, the task.
    Install-Switcher
    if (Test-SignInRoutingOn) { try { Register-SignInRouter } catch { } }
    if (Test-WatchdogInstalled) { try { Install-Watchdog } catch { } }
    "Shortcuts now use the '$ShortcutStyle' style and were made again."
    if ($ShortcutStyle -eq 'plain') {
        'This style runs PowerShell without -ExecutionPolicy Bypass, so your policy has to allow the installed copy. If shortcuts do nothing, run once:'
        '    Set-ExecutionPolicy -Scope CurrentUser RemoteSigned'
    }
    return
}

if ($Uninstall) {
    foreach ($line in @(Uninstall-Switcher -RemoveProfiles:$RemoveProfiles)) { "- $line" }
    return
}

if ($Doctor) {
    Get-Diagnostics
    return
}

if ($Shortcut) {
    $target = Resolve-ClaudeProfile -Name $Shortcut -SkipStatus
    if (-not $target) { throw "There is no Claude profile called '$Shortcut'." }
    # A relative -To is made full here: the shortcut is saved through COM, which resolves it
    # against the process's folder rather than the PowerShell location it was typed in.
    $dirs = $(if ([string]::IsNullOrWhiteSpace($To)) { Get-ShortcutDirs } else { @($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($To)) })
    foreach ($dir in $dirs) { New-ProfileShortcut -Target $target -Directory $dir }
    return
}

if ($List) {
    Get-ProfileList | ForEach-Object {
        $state = if ($_.Pid) { "running (pid $($_.Pid))" } else { 'stopped' }
        $name  = if ($_.Name -ne $_.Id) { "$($_.Name) [$($_.Id)]" } else { $_.Name }
        '{0,-24} {1,-22} {2}' -f $name, $state, $_.Path
    }
    return
}

# ------------------------------------------------------------------ the GUI --

Add-Type -AssemblyName System.Windows.Forms
Initialize-Native

# powershell.exe is not DPI aware, so above 100% scaling Windows stretches its windows and
# they look blurry. This has to run before the first window exists. System aware rather
# than per monitor, which WinForms only supports through an app.config: on a second
# monitor with a different scaling Windows still stretches the window.
[Native.WinApi]::SetProcessDPIAware() | Out-Null

# One switcher at a time. A second copy, for example from clicking the shortcut while
# the first sits in the tray, asks the first to show itself and then leaves.
$instanceIsNew = $false
$script:InstanceMutex = New-Object System.Threading.Mutex($true, 'Local\ClaudeProfileSwitcher', [ref]$instanceIsNew)
$script:ShowSignal    = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', 'Local\ClaudeProfileSwitcher.Show')
if (-not $instanceIsNew) {
    if (-not $Tray) {
        # Hands our right to take the foreground, from the user's click, to the other copy.
        [Native.WinApi]::AllowSetForegroundWindow(-1) | Out-Null
        $script:ShowSignal.Set() | Out-Null
    }
    return
}

$SW_HIDE       = 0
$SW_SHOWNORMAL = 1

# Hide our own console window rather than launching with -WindowStyle Hidden: that
# flag lands in the process STARTUPINFO, and WinForms applies it to the first window
# it shows, so the form itself would come up invisible. Shortcuts use a headless
# console, which has nothing to hide, but the .cmd launcher does not.
$console = [Native.WinApi]::GetConsoleWindow()
if ($console -ne [IntPtr]::Zero) { [Native.WinApi]::ShowWindow($console, $SW_HIDE) | Out-Null }

[System.Windows.Forms.Application]::EnableVisualStyles()
# Labels and buttons draw their text with GDI, as lists and menus do. The default is GDI+,
# whose small text is thin, jagged and widely spaced. Refused once this process has made a
# window, as on a second run from the same console, and only cosmetic, so that is ignored.
try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch { }

# Sizes and positions below are pixels at 100% scaling. Fonts are in points and follow the
# DPI by themselves; everything else goes through the two functions after this.
$screenGraphics = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$uiScale        = $screenGraphics.DpiX / 96
$screenGraphics.Dispose()

<#
    .SYNOPSIS
        Converts a length at 100% scaling to this display's pixels.
    .PARAMETER Pixels
        The length in pixels at 100% scaling.
    .OUTPUTS
        [int]
#>
function Get-ScaledPixels {
    param([Parameter(Mandatory)][int]$Pixels)
    return [int][math]::Round($Pixels * $uiScale)
}

<#
    .SYNOPSIS
        Scales a window laid out in 100% pixels, and everything in it, to this display.
    .DESCRIPTION
        Call it once per window, after its controls are added and before it is shown. WinForms
        does not scale list columns, so those are done by hand. Does nothing at 100%.
    .PARAMETER Window
        The form.
    .PARAMETER List
        A ListView in it whose columns to scale. Optional.
#>
function Set-WindowScale {
    param([Parameter(Mandatory)]$Window, $List)
    if ($uiScale -eq 1) { return }
    $Window.Scale((New-Object System.Drawing.SizeF($uiScale, $uiScale)))
    if ($List) { foreach ($column in $List.Columns) { $column.Width = Get-ScaledPixels $column.Width } }
}

$bg      = [System.Drawing.Color]::FromArgb(250, 249, 245)
$ink     = [System.Drawing.Color]::FromArgb(38, 38, 36)
$muted   = [System.Drawing.Color]::FromArgb(120, 118, 112)
$accent  = [System.Drawing.Color]::FromArgb(203, 123, 93)
$running = [System.Drawing.Color]::FromArgb(46, 125, 74)
$border  = [System.Drawing.Color]::FromArgb(220, 217, 210)

$fontUI    = New-Object System.Drawing.Font('Segoe UI', 9.5)
$fontBold  = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
$fontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
$fontSmall = New-Object System.Drawing.Font('Segoe UI', 8.5)

$defaultProfile = Resolve-ClaudeProfile -Name $script:DefaultName -SkipStatus
$null           = Get-ProfileIconPath -Target $defaultProfile
$appIcon        = [System.Drawing.Icon]::FromHandle((New-BadgedBitmap -Size (Get-ScaledPixels 32)).GetHicon())

$form                 = New-Object System.Windows.Forms.Form
$form.Text            = 'Claude Profile Switcher'
$form.ClientSize      = New-Object System.Drawing.Size(744, 481)
$form.MinimumSize     = New-Object System.Drawing.Size(700, 440)
$form.StartPosition   = 'CenterScreen'
$form.BackColor       = $bg
$form.Font            = $fontUI
$form.KeyPreview      = $true
$form.Icon            = $appIcon

$title           = New-Object System.Windows.Forms.Label
$title.Text      = 'Claude accounts'
$title.Font      = $fontTitle
$title.ForeColor = $ink
$title.Location  = New-Object System.Drawing.Point(20, 16)
$title.Size      = New-Object System.Drawing.Size(400, 28)
$form.Controls.Add($title)

$subtitle           = New-Object System.Windows.Forms.Label
$subtitle.Text      = 'Each profile is a separate login. Several can run at the same time. Right-click a profile for more.'
$subtitle.Font      = $fontSmall
$subtitle.ForeColor = $muted
$subtitle.Location  = New-Object System.Drawing.Point(21, 44)
$subtitle.Size      = New-Object System.Drawing.Size(700, 18)
$form.Controls.Add($subtitle)

$images            = New-Object System.Windows.Forms.ImageList
$images.ColorDepth = 'Depth32Bit'
$images.ImageSize  = New-Object System.Drawing.Size((Get-ScaledPixels 20), (Get-ScaledPixels 20))

$listView                       = New-Object System.Windows.Forms.ListView
$listView.Location              = New-Object System.Drawing.Point(20, 72)
$listView.Size                  = New-Object System.Drawing.Size(704, 318)
$listView.View                  = 'Details'
$listView.FullRowSelect         = $true
$listView.MultiSelect           = $false
$listView.HideSelection         = $false
$listView.BackColor             = [System.Drawing.Color]::White
$listView.ForeColor             = $ink
$listView.Anchor                = 'Top,Left,Right,Bottom'
$listView.SmallImageList        = $images
$listView.Columns.Add('Profile', 210)  | Out-Null
$listView.Columns.Add('Status', 150)   | Out-Null
$listView.Columns.Add('Last used', 170)| Out-Null
$listView.Columns.Add('', 150)         | Out-Null
$form.Controls.Add($listView)

# First run: only the original account exists, so say what to do next.
$emptyHint           = New-Object System.Windows.Forms.Label
$emptyHint.Text      = "Only your original account is here so far.`r`nClick Add account to sign in to another one in its own window."
$emptyHint.TextAlign = 'MiddleCenter'
$emptyHint.ForeColor = $muted
$emptyHint.BackColor = [System.Drawing.Color]::White
$emptyHint.Location  = New-Object System.Drawing.Point(1, 120)
$emptyHint.Size      = New-Object System.Drawing.Size(700, 60)
$emptyHint.Anchor    = 'Top,Left,Right'
$emptyHint.Visible   = $false
$listView.Controls.Add($emptyHint)

$statusLine           = New-Object System.Windows.Forms.Label
$statusLine.Font      = $fontSmall
$statusLine.ForeColor = $muted
$statusLine.Location  = New-Object System.Drawing.Point(21, 398)
$statusLine.Size      = New-Object System.Drawing.Size(500, 18)
$statusLine.Anchor    = 'Left,Right,Bottom'
$form.Controls.Add($statusLine)

$chkTray           = New-Object System.Windows.Forms.CheckBox
$chkTray.Text      = 'Keep running in the tray'
$chkTray.Font      = $fontSmall
$chkTray.ForeColor = $muted
$chkTray.Location  = New-Object System.Drawing.Point(544, 396)
$chkTray.Size      = New-Object System.Drawing.Size(180, 22)
$chkTray.Anchor    = 'Right,Bottom'
$chkTray.Checked   = ((Get-Setting 'KeepInTray') -ne $false)
$chkTray.Add_CheckedChanged({ Set-Setting 'KeepInTray' $chkTray.Checked })
$form.Controls.Add($chkTray)

<#
    .SYNOPSIS
        Adds a flat button to the switcher window's bottom row.
    .PARAMETER Text
        The caption.
    .PARAMETER X
        Left edge in pixels at 100% scaling; the row sits at y 426.
    .PARAMETER Width
        Width in pixels at 100% scaling. Default 108.
    .PARAMETER Primary
        Draw it in the accent colour with bold text.
    .PARAMETER Anchor
        The button's Anchor. Default 'Left,Bottom'.
    .OUTPUTS
        [System.Windows.Forms.Button]
#>
function New-Button {
    param([string]$Text, [int]$X, [int]$Width = 108, [switch]$Primary, [string]$Anchor = 'Left,Bottom')
    $b           = New-Object System.Windows.Forms.Button
    $b.Text      = $Text
    $b.Location  = New-Object System.Drawing.Point($X, 426)
    $b.Size      = New-Object System.Drawing.Size($Width, 34)
    $b.FlatStyle = 'Flat'
    $b.Anchor    = $Anchor
    $b.Cursor    = [System.Windows.Forms.Cursors]::Hand
    if ($Primary) {
        $b.BackColor                 = $accent
        $b.ForeColor                 = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
        $b.Font                      = $fontBold
    } else {
        $b.BackColor                  = [System.Drawing.Color]::White
        $b.ForeColor                  = $ink
        $b.FlatAppearance.BorderColor = $border
        $b.FlatAppearance.BorderSize  = 1
    }
    $form.Controls.Add($b)
    return $b
}

$btnLaunch   = New-Button -Text 'Launch'          -X 20  -Width 100 -Primary
$btnNew      = New-Button -Text 'Add account'     -X 128 -Width 104
$btnRename   = New-Button -Text 'Edit...'         -X 240 -Width 80
$btnShortcut = New-Button -Text 'Shortcuts'       -X 328 -Width 92
$btnTransfer = New-Button -Text 'Transfer chats'  -X 428 -Width 112
$btnClose    = New-Button -Text 'Close'           -X 548 -Width 80
$btnDelete   = New-Button -Text 'Delete'          -X 636 -Width 88 -Anchor 'Right,Bottom'

Set-WindowScale -Window $form -List $listView

$tips = New-Object System.Windows.Forms.ToolTip
$tips.SetToolTip($btnNew, 'Opens Claude at a fresh sign-in screen for another account (Ctrl+N)')
$tips.SetToolTip($btnShortcut, 'Desktop and Start menu shortcuts that open this account directly')
$tips.SetToolTip($btnTransfer, 'Copy Claude Code chats from this account to another one')
$tips.SetToolTip($btnClose, "Close this account's Claude window and end its process")
$tips.SetToolTip($btnRename, 'Name, badge colour, environment variables and launch flags (F2)')

<#
    .SYNOPSIS
        Returns the list image key for a profile's badged icon (20 px at 100% scaling), adding
        the image when needed.
    .DESCRIPTION
        Keyed by profile id and badge letter.
    .PARAMETER Target
        A profile object.
    .OUTPUTS
        [string]
#>
function Get-ProfileImageKey {
    param([Parameter(Mandatory)]$Target)
    $letter = $(if ($Target.IsDefault) { '' } else { Get-BadgeLetter -Label $Target.Name })
    $key = "$($Target.Id)|$letter"
    if (-not $images.Images.ContainsKey($key)) {
        $color = $(if ($letter) { Get-ProfileColor -Id $Target.Id } else { $null })
        $images.Images.Add($key, (New-BadgedBitmap -Size $images.ImageSize.Width -Letter $letter -Color $color))
    }
    return $key
}

$script:ListSignature = ''

<#
    .SYNOPSIS
        Refreshes the profile list, the status line and the buttons.
    .DESCRIPTION
        Skips the rebuild when no profile's id, name, process or last-used time has changed,
        unless Force is given. The selected profile stays selected; otherwise the first row
        is.
    .PARAMETER Force
        Rebuild even when nothing has changed.
#>
function Update-List {
    param([switch]$Force)
    $selectedId = $null
    if ($listView.SelectedItems.Count -gt 0) { $selectedId = $listView.SelectedItems[0].Tag.Id }

    $profiles = @(Get-ProfileList)
    # The timer calls this every few seconds. Rebuilding an unchanged list only flickers.
    $sig = ($profiles | ForEach-Object { "$($_.Id)|$($_.Name)|$($_.Pid)|$($_.LastUsed)" }) -join ';'
    if (-not $Force -and $sig -eq $script:ListSignature) { return }
    $script:ListSignature = $sig

    $kept = Get-KeptProfiles
    $listView.BeginUpdate()
    $listView.Items.Clear()
    foreach ($p in $profiles) {
        $item = New-Object System.Windows.Forms.ListViewItem($p.Name)
        $item.ImageKey = Get-ProfileImageKey -Target $p
        $item.UseItemStyleForSubItems = $false
        if ($p.Pid) {
            $item.SubItems.Add('Running') | Out-Null
            $item.SubItems[1].ForeColor = $running
        } else {
            $item.SubItems.Add('Not running') | Out-Null
            $item.SubItems[1].ForeColor = $muted
        }
        if ($p.Pid) {
            $item.SubItems.Add('now') | Out-Null
        } elseif ($p.LastUsed) {
            $item.SubItems.Add($p.LastUsed.ToString('d MMM yyyy, HH:mm')) | Out-Null
        } else {
            $item.SubItems.Add('never') | Out-Null
        }
        $item.SubItems[2].ForeColor = $muted
        $note = $(if ($p.IsDefault) { 'your original' }
                  elseif ($p.Id -eq $script:JustAdded -and $p.Name -eq $p.Id) { 'new - F2 to rename' }
                  elseif ($kept[$p.Id]) { 'kept running' }
                  elseif ($p.Name -ne $p.Id) { "folder: $($p.Id)" }
                  else { '' })
        $item.SubItems.Add($note) | Out-Null
        $item.SubItems[3].ForeColor = $muted
        $item.Tag = $p
        $listView.Items.Add($item) | Out-Null
    }
    $listView.EndUpdate()
    $emptyHint.Visible = ($profiles.Count -eq 1)

    foreach ($i in $listView.Items) { if ($i.Tag.Id -eq $selectedId) { $i.Selected = $true; $i.Focused = $true } }
    if ($listView.SelectedItems.Count -eq 0 -and $listView.Items.Count -gt 0) { $listView.Items[0].Selected = $true }

    $count = @($profiles | Where-Object { $_.Pid }).Count
    $label = $(if ($script:ClaudeApp.Version -eq 'unknown') { $script:ClaudeApp.Kind } else { $script:ClaudeApp.Version })
    # Kept deliberately ASCII only: without a BOM, Windows PowerShell 5.1 reads this file
    # using the system codepage, so non-ASCII here renders as garbage on other locales.
    $statusLine.Text = "$($profiles.Count) profile(s), $count running   |   Claude $label   |   Switcher $($script:SwitcherVersion)" +
                       $(if ($script:UpdateAvailable) { "   |   $($script:UpdateAvailable) is out: tray icon > Update" } else { '' })
    Update-Buttons
}

<#
    .SYNOPSIS
        Returns the profile of the selected row.
    .OUTPUTS
        The profile object, or $null when nothing is selected.
#>
function Get-SelectedProfile {
    if ($listView.SelectedItems.Count -eq 0) { return $null }
    return $listView.SelectedItems[0].Tag
}

<#
    .SYNOPSIS
        Sets the Launch, Close and Delete buttons for the selected profile.
    .DESCRIPTION
        Launch reads 'Switch to' for a running profile; Close is enabled only for a running
        one, and Delete for any but Default.
#>
function Update-Buttons {
    $p = Get-SelectedProfile
    $btnLaunch.Text    = $(if ($p -and $p.Pid) { 'Switch to' } else { 'Launch' })
    $btnClose.Enabled  = [bool]($p -and $p.Pid)
    $btnDelete.Enabled = [bool]($p -and -not $p.IsDefault)
}

<#
    .SYNOPSIS
        Selects a profile's row and scrolls it into view.
    .PARAMETER Id
        The profile id.
#>
function Select-ProfileRow {
    param([string]$Id)
    foreach ($i in $listView.Items) { if ($i.Tag.Id -eq $Id) { $i.Selected = $true; $i.Focused = $true; $i.EnsureVisible() } }
}

function Show-Prompt {
    param([string]$Message, [string]$Title, [string]$OkText = 'OK', [string]$Initial = '')
    $dlg                 = New-Object System.Windows.Forms.Form
    $dlg.Text            = $Title
    $dlg.ClientSize      = New-Object System.Drawing.Size(404, 141)
    $dlg.StartPosition   = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.ShowInTaskbar   = $false
    $dlg.BackColor       = $bg
    $dlg.Font            = $fontUI

    $lbl           = New-Object System.Windows.Forms.Label
    $lbl.Text      = $Message
    $lbl.Location  = New-Object System.Drawing.Point(16, 16)
    $lbl.Size      = New-Object System.Drawing.Size(376, 34)
    $lbl.ForeColor = $ink
    $dlg.Controls.Add($lbl)

    $box          = New-Object System.Windows.Forms.TextBox
    $box.Location = New-Object System.Drawing.Point(18, 56)
    $box.Size     = New-Object System.Drawing.Size(372, 26)
    $box.Text     = $Initial
    $box.SelectAll()
    $dlg.Controls.Add($box)

    $y = 96

    $ok              = New-Object System.Windows.Forms.Button
    $ok.Text         = $OkText
    $ok.Location     = New-Object System.Drawing.Point(202, $y)
    $ok.Size         = New-Object System.Drawing.Size(90, 32)
    $ok.DialogResult = 'OK'
    $dlg.Controls.Add($ok)

    $cancel              = New-Object System.Windows.Forms.Button
    $cancel.Text         = 'Cancel'
    $cancel.Location     = New-Object System.Drawing.Point(300, $y)
    $cancel.Size         = New-Object System.Drawing.Size(90, 32)
    $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($cancel)

    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    Set-WindowScale -Window $dlg
    if ($dlg.ShowDialog($form) -eq 'OK') {
        return [pscustomobject]@{ Text = $box.Text.Trim() }
    }
    return $null
}

function Show-Message {
    param([string]$Text, [string]$Caption, [string]$Buttons = 'OK', [string]$Icon = 'Information')
    # Owned by the window only while it is on screen. From the tray, an owner that is
    # hidden would push the message box behind everything else.
    if ($form.Visible) { return [System.Windows.Forms.MessageBox]::Show($form, $Text, $Caption, $Buttons, $Icon) }
    return [System.Windows.Forms.MessageBox]::Show($Text, $Caption, $Buttons, $Icon)
}

<#
    .SYNOPSIS
        Launches or switches to a profile from the window or tray.
    .DESCRIPTION
        A newly started profile gets an identity watch. Progress goes to the status line,
        errors to a message box.
    .PARAMETER Target
        The profile object.
#>
function Invoke-LaunchProfile {
    param([Parameter(Mandatory)]$Target)
    try {
        $how = Start-ClaudeProfile -Id $Target.Id
        if ($how -eq 'started') { Add-IdentityWatch -Target $Target }
        # The refresh timer flips the row to Running once the window is up.
        $statusLine.Text = $(if ($how -eq 'focused') { "Switched to '$($Target.Name)'." } else { "Starting '$($Target.Name)'..." })
    } catch {
        Show-Message $_.Exception.Message 'Could not launch' 'OK' 'Error' | Out-Null
    }
}

$script:IdentityWatches = New-Object System.Collections.Generic.List[object]

<#
    .SYNOPSIS
        Queues an identity watch for a profile the window just launched.
    .DESCRIPTION
        Starts the 150 ms watch timer. Does nothing for Default.
    .PARAMETER Target
        The profile launched.
#>
function Add-IdentityWatch {
    param([Parameter(Mandatory)]$Target)
    if ($Target.IsDefault) { return }
    $script:IdentityWatches.Add((New-IdentityWatch -Target $Target -Process $script:LaunchedProcess))
    $watchTimer.Start()
}

<#
    .SYNOPSIS
        Adds a numbered account from the window or tray.
    .DESCRIPTION
        Asks about sign-in routing first if that has never been asked, creates and opens the
        account, queues its identity watch and selects its row, marked as new until renamed.
        Errors are shown in a message box.
#>
function Invoke-AddAccount {
    try {
        Request-SignInRouting -Owner $(if ($form.Visible) { $form } else { $null })
        $created = Add-ClaudeAccount
    } catch {
        Show-Message $_.Exception.Message 'Could not add an account' 'OK' 'Error' | Out-Null
        return
    }
    Add-IdentityWatch -Target $created
    $script:JustAdded = $created.Id
    Update-List -Force
    Select-ProfileRow -Id $created.Id
    $statusLine.Text = "Sign in to '$($created.Name)' in the new Claude window. Press F2 here to name it and pick its colour."
}

<#
    .SYNOPSIS
        Closes a running profile from the window or tray.
    .DESCRIPTION
        Errors are shown in a message box.
    .PARAMETER Target
        The profile to close; the selected one when omitted. Nothing happens when it is not
        running.
#>
function Invoke-CloseProfile {
    param($Target)
    if (-not $Target) { $Target = Get-SelectedProfile }
    if (-not $Target -or -not $Target.Pid) { return }
    $statusLine.Text = "Closing '$($Target.Name)'..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $result = Stop-ClaudeProfile -Id $Target.Id
        Update-List -Force
        $statusLine.Text = $(if ($result -eq 'closed') { "Closed '$($Target.Name)'." } else { "'$($Target.Name)' was not open." })
    } catch {
        Show-Message $_.Exception.Message 'Could not close' 'OK' 'Error' | Out-Null
    }
}

<#
    .SYNOPSIS
        Closes a profile and launches it again.
    .DESCRIPTION
        When closing fails it does not launch, because that would only bring the old process
        forward.
    .PARAMETER Target
        The profile to restart; the selected one when omitted.
#>
function Invoke-RestartProfile {
    param($Target)
    if (-not $Target) { $Target = Get-SelectedProfile }
    if (-not $Target) { return }
    $statusLine.Text = "Restarting '$($Target.Name)'..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        Stop-ClaudeProfile -Id $Target.Id | Out-Null
    } catch {
        # Launching now would only bring the old copy forward, with its old flags.
        Show-Message $_.Exception.Message 'Could not restart' 'OK' 'Error' | Out-Null
        Update-List -Force
        return
    }
    Invoke-LaunchProfile -Target $Target
}

$script:UpdateAvailable  = $null
$script:RestartAfterExit = $false

<#
    .SYNOPSIS
        Loads the result of the background update check into $script:UpdateAvailable.
    .DESCRIPTION
        Reads update-available.json and keeps its version only when it is newer than the
        update target's. Otherwise, or when the file is missing or unreadable,
        $script:UpdateAvailable is $null.
#>
function Read-UpdateInfo {
    $script:UpdateAvailable = $null
    if (-not (Test-Path -LiteralPath $script:UpdateInfoPath)) { return }
    try {
        $info = Get-Content -LiteralPath $script:UpdateInfoPath -Raw | ConvertFrom-Json
        if ((Compare-SwitcherVersion -A ([string]$info.Version) -B (Get-UpdateTargetVersion)) -gt 0) { $script:UpdateAvailable = [string]$info.Version }
    } catch { }
}

# In a process of its own, with this same script, so a slow connection never freezes
# the window. The result lands in update-available.json.

<#
    .SYNOPSIS
        Starts the update check in a separate, hidden process.
    .DESCRIPTION
        Saves the time as LastUpdateCheck, then runs this script with -CheckUpdate through a
        headless conhost (Windows 10 1809 and later) or a hidden PowerShell. It does not
        wait; the result lands in update-available.json.
#>
function Start-UpdateCheck {
    Set-Setting 'LastUpdateCheck' (Get-Date).ToString('o')
    $ps      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $cmd     = "-NoProfile -ExecutionPolicy Bypass -File `"$($script:ScriptPath)`" -CheckUpdate"
    if ([Environment]::OSVersion.Version.Build -ge 17763 -and (Test-Path -LiteralPath $conhost)) {
        Start-Process -FilePath $conhost -ArgumentList "--headless `"$ps`" $cmd"
    } else {
        Start-Process -FilePath $ps -ArgumentList $cmd -WindowStyle Hidden
    }
}

<#
    .SYNOPSIS
        Checks for an update from the tray menu and installs it if the user agrees.
    .DESCRIPTION
        Errors and "you have the latest version" are shown in message boxes, and a declined
        download is deleted. After an install it sets $script:RestartAfterExit and exits, so
        the window opens again on the new version once this copy has let go of its mutex.
#>
function Invoke-UpdateSwitcher {
    $statusLine.Text = 'Checking for updates...'
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $found = Find-SwitcherUpdate
    } catch {
        Show-Message "Could not check for updates: $($_.Exception.Message)" 'Update' 'OK' 'Warning' | Out-Null
        Update-List -Force
        return
    }
    if (-not $found) {
        Remove-Item -LiteralPath $script:UpdateInfoPath -Force -ErrorAction SilentlyContinue
        $script:UpdateAvailable = $null
        Update-List -Force
        Show-Message "You have the latest version ($($script:SwitcherVersion))." 'Update' | Out-Null
        return
    }
    $answer = Show-Message "Version $($found.Version) is available; you have $(Get-UpdateTargetVersion).`n`nInstall it now? The switcher closes and opens again. Your accounts are not touched." 'Update' 'YesNo' 'Question'
    if ($answer -ne 'Yes') {
        Remove-Item -LiteralPath $found.Path -Force -ErrorAction SilentlyContinue
        Update-List -Force
        return
    }
    try {
        Install-SwitcherUpdate -Found $found
    } catch {
        Show-Message "Could not install the update: $($_.Exception.Message)" 'Update' 'OK' 'Error' | Out-Null
        return
    }
    # Started again from the finally block, once this copy has let go of the mutex.
    $script:RestartAfterExit = $true
    Exit-Switcher
}

<#
    .SYNOPSIS
        Copies the diagnostics report to the clipboard, from the tray menu.
    .DESCRIPTION
        Errors are shown in a message box.
#>
function Invoke-CopyDiagnostics {
    try {
        Set-Clipboard -Value (Get-Diagnostics)
        $statusLine.Text = 'Diagnostics copied. Paste them into a GitHub issue; your user name is replaced.'
    } catch {
        Show-Message $_.Exception.Message 'Could not copy' 'OK' 'Warning' | Out-Null
    }
}

<#
    .SYNOPSIS
        Runs Uninstall-Switcher from the tray menu after asking, then exits.
    .DESCRIPTION
        Profiles and settings.json are kept. The result is shown in a message box; after an
        error the switcher stays open.
#>
function Invoke-UninstallSwitcher {
    $answer = Show-Message "Remove the switcher's shortcuts, its watchdog task, sign-in routing and its installed copy?`n`nYour accounts stay signed in, in their folders, and settings.json is kept. Delete those by hand, or run -Uninstall -RemoveProfiles." 'Uninstall' 'YesNo' 'Warning'
    if ($answer -ne 'Yes') { return }
    try {
        $done = @(Uninstall-Switcher)
    } catch {
        Show-Message $_.Exception.Message 'Uninstall' 'OK' 'Error' | Out-Null
        return
    }
    # Uninstall-Switcher reports what it could not do in its result instead of throwing. Then
    # the switcher stays open, so the rest can be tried again or done by hand.
    $failed = @($done | Where-Object { $_ -like 'could not *' -or $_ -like "kept '*" })
    if ($failed.Count) {
        Show-Message ("Partly done. These steps did not work:`n`n- " + ($failed -join "`n- ") + "`n`nEverything else:`n`n- " + (@($done | Where-Object { $failed -notcontains $_ }) -join "`n- ")) 'Uninstall' 'OK' 'Warning' | Out-Null
        return
    }
    Show-Message ("Done:`n`n- " + ($done -join "`n- ")) 'Uninstall' | Out-Null
    Exit-Switcher
}

function Switch-SignInRouting {
    $owner = $(if ($form.Visible) { $form } else { $null })
    try {
        if (Test-SignInRoutingOn) {
            $done = @(Disable-SignInRouting)
            $msg  = 'Sign-in routing is off. Browser sign-ins go to your original account again.'
            if ($done.Count) { $msg += "`n`n- " + ($done -join "`n- ") }
            Show-Message $msg 'Sign-in routing' | Out-Null
            return
        }
        Request-SignInRouting -Owner $owner -Again
        if ((Test-SignInRoutingOn) -and (Test-RouterChosen)) {
            Show-Message 'Sign-in routing is on. Browser sign-ins now go to the account that asked for them.' 'Sign-in routing' | Out-Null
        }
    } catch {
        Show-Message $_.Exception.Message 'Sign-in routing' 'OK' 'Error' | Out-Null
    }
}

# Name, badge colour, environment variables and launch flags for one account. Returns
# what was entered, or $null on Cancel.
function Show-EditDialog {
    param([Parameter(Mandatory)]$Target)
    $storeDefault = ($Target.IsDefault -and $script:ClaudeApp.Kind -eq 'Msix')
    $dlg                 = New-Object System.Windows.Forms.Form
    $dlg.Text            = "Edit '$($Target.Name)'"
    $dlg.ClientSize      = New-Object System.Drawing.Size(464, 461)
    $dlg.StartPosition   = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.ShowInTaskbar   = $false
    $dlg.BackColor       = $bg
    $dlg.Font            = $fontUI

    function Add-Label([string]$Text, [int]$Y, [switch]$Small) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $Text; $l.Location = New-Object System.Drawing.Point(18, $Y)
        $l.Size = New-Object System.Drawing.Size(430, 18); $l.ForeColor = $(if ($Small) { $muted } else { $ink })
        if ($Small) { $l.Font = $fontSmall }
        $dlg.Controls.Add($l)
    }

    Add-Label 'Name' 14
    $name          = New-Object System.Windows.Forms.TextBox
    $name.Location = New-Object System.Drawing.Point(18, 34)
    $name.Size     = New-Object System.Drawing.Size(430, 26)
    $name.Text     = $Target.Name
    $dlg.Controls.Add($name)

    Add-Label 'Badge colour' 72
    $script:EditColor = $(if ($Target.IsDefault) { -1 } else { Get-ProfileColorIndex -Id $Target.Id })
    for ($i = 0; $i -lt $script:Palette.Count; $i++) {
        $sw           = New-Object System.Windows.Forms.Button
        $sw.Location  = New-Object System.Drawing.Point((18 + $i * 40), 92)
        $sw.Size      = New-Object System.Drawing.Size(32, 32)
        $sw.FlatStyle = 'Flat'
        $sw.BackColor = Get-PaletteColor -Index $i
        $sw.Tag       = $i
        $sw.Enabled   = -not $Target.IsDefault
        $sw.Cursor    = [System.Windows.Forms.Cursors]::Hand
        $sw.FlatAppearance.BorderColor = $ink
        $sw.Add_Click({
            $script:EditColor = [int]$this.Tag
            foreach ($b in $this.Parent.Controls) { if ($b.Tag -is [int]) { $b.FlatAppearance.BorderSize = $(if ($b.Tag -eq $script:EditColor) { 3 } else { 0 }) } }
        })
        $sw.FlatAppearance.BorderSize = $(if ($i -eq $script:EditColor) { 3 } else { 0 })
        $dlg.Controls.Add($sw)
    }
    if ($Target.IsDefault) { Add-Label 'Your original account keeps the plain Claude icon.' 128 -Small }

    Add-Label 'Environment variables, one per line as NAME=value' 150
    $envBox            = New-Object System.Windows.Forms.TextBox
    $envBox.Multiline  = $true
    $envBox.ScrollBars = 'Vertical'
    $envBox.AcceptsReturn = $true
    $envBox.Location   = New-Object System.Drawing.Point(18, 170)
    $envBox.Size       = New-Object System.Drawing.Size(430, 96)
    $envBox.Font       = New-Object System.Drawing.Font('Consolas', 9.5)
    $envBox.Text       = ConvertTo-EnvLines -Vars (Get-ProfileMap -Setting 'ProfileEnv')[$Target.Id]
    $envBox.Enabled    = -not $storeDefault
    $dlg.Controls.Add($envBox)

    Add-Label 'Extra launch flags' 278
    $flags          = New-Object System.Windows.Forms.TextBox
    $flags.Location = New-Object System.Drawing.Point(18, 298)
    $flags.Size     = New-Object System.Drawing.Size(430, 26)
    $flags.Font     = New-Object System.Drawing.Font('Consolas', 9.5)
    # Through Get-ProfileArgs, which quotes list items that contain spaces, so saving keeps
    # each one a single argument.
    $flags.Text     = Get-ProfileArgs -Id $Target.Id
    $flags.Enabled  = -not $storeDefault
    $dlg.Controls.Add($flags)
    Add-Label $(if ($storeDefault) { 'Your original account starts through the Store, which takes no variables or flags.' }
                else { 'Variables and flags reach Claude the next time this account starts.' }) 330 -Small

    $keep          = New-Object System.Windows.Forms.CheckBox
    $keep.Text     = 'Keep running: reopen it after a Claude update, a logoff or a restart'
    $keep.Location = New-Object System.Drawing.Point(18, 356)
    $keep.Size     = New-Object System.Drawing.Size(440, 22)
    $keep.Checked  = [bool](Get-KeptProfiles)[$Target.Id]
    $dlg.Controls.Add($keep)
    Add-Label 'A scheduled task looks every two minutes. Closing it yourself leaves it closed.' 378 -Small

    $ok              = New-Object System.Windows.Forms.Button
    $ok.Text         = 'Save'
    $ok.Location     = New-Object System.Drawing.Point(262, 410)
    $ok.Size         = New-Object System.Drawing.Size(90, 32)
    $ok.DialogResult = 'OK'
    $dlg.Controls.Add($ok)
    $cancel              = New-Object System.Windows.Forms.Button
    $cancel.Text         = 'Cancel'
    $cancel.Location     = New-Object System.Drawing.Point(358, 410)
    $cancel.Size         = New-Object System.Drawing.Size(90, 32)
    $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    Set-WindowScale -Window $dlg
    if ($dlg.ShowDialog($form) -ne 'OK') { return $null }
    return [pscustomobject]@{ Name = $name.Text.Trim(); ColorIndex = $script:EditColor; EnvText = $envBox.Text; Flags = $flags.Text.Trim(); KeepRunning = $keep.Checked }
}

function Invoke-EditProfile {
    $p = Get-SelectedProfile
    if (-not $p) { return }
    $entered = Show-EditDialog -Target $p
    if (-not $entered) { return }
    # The name is the one field that can be refused, so it is checked before anything is
    # saved: a refused edit then changes nothing.
    $renaming = ($entered.Name -and $entered.Name -cne $p.Name)
    if ($renaming) {
        $err = Test-ProfileName -Name $entered.Name -ExceptId $p.Id
        if ($err) { Show-Message "$err`n`nNothing was saved." 'Could not save' 'OK' 'Warning' | Out-Null; return }
    }
    try {
        $parsed = ConvertFrom-EnvLines -Text $entered.EnvText
        if ($parsed.Invalid.Count) {
            Show-Message "These lines are not NAME=value with a name made of letters, digits and _ (not starting with a digit), so they were left out:`n`n$($parsed.Invalid -join "`n")" 'Environment variables' 'OK' 'Warning' | Out-Null
        }
        $storeDefault = ($p.IsDefault -and $script:ClaudeApp.Kind -eq 'Msix')
        $launchChanged = $false
        if (-not $storeDefault) {
            $oldEnv  = ConvertTo-EnvLines -Vars (Get-ProfileMap -Setting 'ProfileEnv')[$p.Id]
            $oldArgs = Get-ProfileArgs -Id $p.Id
            Set-ProfileMapEntry -Setting 'ProfileEnv'  -Id $p.Id -Value $(if ($parsed.Vars.Count) { $parsed.Vars } else { $null })
            Set-ProfileMapEntry -Setting 'ProfileArgs' -Id $p.Id -Value $(if ($entered.Flags) { $entered.Flags } else { $null })
            $launchChanged = ((ConvertTo-EnvLines -Vars $parsed.Vars) -ne $oldEnv) -or ($entered.Flags -ne $oldArgs)
        }
        if ($entered.KeepRunning -ne [bool](Get-KeptProfiles)[$p.Id]) {
            Set-ProfileMapEntry -Setting 'KeepRunning' -Id $p.Id -Value $(if ($entered.KeepRunning) { $true } else { $null })
            try { Sync-Watchdog } catch { Show-Message "The choice is saved, but the watchdog task could not be changed: $($_.Exception.Message)" 'Keep running' 'OK' 'Warning' | Out-Null }
        }
        $current = $p
        if (-not $p.IsDefault -and $entered.ColorIndex -ge 0 -and $entered.ColorIndex -ne (Get-ProfileColorIndex -Id $p.Id)) {
            Set-ProfileChosenColor -Id $p.Id -Index $entered.ColorIndex
            # New colour, new icon file, new identity: the window, the list and the
            # shortcuts all pick it up.
            foreach ($k in @($script:IdentityIcons.Keys | Where-Object { $_ -like "$($p.Id)|*" })) { $script:IdentityIcons.Remove($k) }
            foreach ($k in @($images.Images.Keys | Where-Object { $_ -like "$($p.Id)|*" })) { $images.Images.RemoveByKey($k) }
            Get-ProfileIconPath -Target $current -Refresh | Out-Null
            $removed = @(Remove-ProfileShortcuts -Label $current.Name)
            foreach ($lnk in $removed) { New-ProfileShortcut -Target $current -Directory (Split-Path $lnk -Parent) | Out-Null }
        }
        if ($renaming) {
            $current = Rename-ClaudeProfile -Target $current -NewName $entered.Name
        }
        try { Update-RunningProfileIdentity } catch { }
        Update-List -Force
        Select-ProfileRow -Id $p.Id
        $statusLine.Text = "Saved '$($current.Name)'."
        if ($launchChanged -and $p.Pid) {
            $answer = Show-Message "'$($current.Name)' is open. Its new variables or flags apply when it starts again.`n`nRestart it now?" 'Restart to apply' 'YesNo' 'Question'
            if ($answer -eq 'Yes') { Invoke-RestartProfile -Target (Resolve-ClaudeProfile -Name $p.Id -SkipStatus) }
        }
    } catch {
        Show-Message $_.Exception.Message 'Could not save' 'OK' 'Warning' | Out-Null
    }
}

function Invoke-AddShortcuts {
    $p = Get-SelectedProfile
    if (-not $p) { return }
    try {
        foreach ($dir in Get-ShortcutDirs) { New-ProfileShortcut -Target $p -Directory $dir | Out-Null }
        $statusLine.Text = "Added 'Claude - $($p.Name)' to the desktop and Start menu."
    } catch {
        Show-Message $_.Exception.Message 'Could not create shortcut' 'OK' 'Error' | Out-Null
    }
}

function Invoke-OpenFolder {
    $p = Get-SelectedProfile
    if (-not $p) { return }
    if (Test-Path -LiteralPath $p.Path) {
        Start-Process 'explorer.exe' -ArgumentList "`"$($p.Path)`""
    } else {
        Show-Message 'This profile has no folder yet. It is created the first time you launch it.' 'Nothing there yet' | Out-Null
    }
}

<#
    .SYNOPSIS
        Deletes the selected profile from the window, after asking.
    .DESCRIPTION
        Does nothing for Default. A running profile is closed first. Errors are shown in a
        message box.
#>
function Invoke-DeleteProfile {
    $p = Get-SelectedProfile
    if (-not $p -or $p.IsDefault) { return }
    $open = $(if ($p.Pid) { "`n`nIt is open now and will be closed first." } else { '' })
    $answer = Show-Message "Delete the '$($p.Name)' profile and sign that account out on this computer?`n`nIts folder, saved login and shortcuts are removed. Your other profiles are untouched.$open" `
                           'Delete profile' 'YesNo' 'Warning'
    if ($answer -ne 'Yes') { return }
    try {
        if ($p.Pid) { Stop-ClaudeProfile -Id $p.Id | Out-Null }
        Remove-ClaudeProfile -Target $p
        Update-List -Force
        $statusLine.Text = "Deleted '$($p.Name)'."
    } catch {
        Show-Message $_.Exception.Message 'Could not delete' 'OK' 'Warning' | Out-Null
    }
}

function Show-TransferDialog {
    param([Parameter(Mandatory)]$Source)

    $sessions = @(Get-CodeSessions -Source $Source)
    $targets  = @(Get-ProfileList | Where-Object { $_.Id -ne $Source.Id })
    if ($sessions.Count -eq 0) {
        Show-Message "'$($Source.Name)' has no Claude Code chats to transfer." 'Nothing to transfer' | Out-Null
        return
    }
    if ($targets.Count -eq 0) {
        Show-Message 'Create a second profile first, then transfer chats to it.' 'No other account' | Out-Null
        return
    }

    $dlg                 = New-Object System.Windows.Forms.Form
    $dlg.Text            = 'Transfer Claude Code chats'
    $dlg.ClientSize      = New-Object System.Drawing.Size(684, 461)
    $dlg.MinimumSize     = New-Object System.Drawing.Size(560, 400)
    $dlg.StartPosition   = 'CenterParent'
    $dlg.ShowInTaskbar   = $false
    $dlg.MinimizeBox     = $false
    $dlg.BackColor       = $bg
    $dlg.Font            = $fontUI

    $hdr           = New-Object System.Windows.Forms.Label
    $hdr.Text      = "Chats in '$($Source.Name)'"
    $hdr.Font      = $fontBold
    $hdr.ForeColor = $ink
    $hdr.Location  = New-Object System.Drawing.Point(16, 14)
    $hdr.Size      = New-Object System.Drawing.Size(400, 22)
    $dlg.Controls.Add($hdr)

    $all          = New-Object System.Windows.Forms.CheckBox
    $all.Text     = 'Select all'
    $all.AutoSize = $true
    $all.Location = New-Object System.Drawing.Point(560, 14)
    $all.Anchor   = 'Top,Right'
    $dlg.Controls.Add($all)

    $lv               = New-Object System.Windows.Forms.ListView
    $lv.Location      = New-Object System.Drawing.Point(16, 40)
    $lv.Size          = New-Object System.Drawing.Size(652, 300)
    $lv.View          = 'Details'
    $lv.CheckBoxes    = $true
    $lv.FullRowSelect = $true
    $lv.BackColor     = [System.Drawing.Color]::White
    $lv.Anchor        = 'Top,Left,Right,Bottom'
    $lv.Columns.Add('Chat', 340)    | Out-Null
    $lv.Columns.Add('Folder', 150)  | Out-Null
    $lv.Columns.Add('Updated', 140) | Out-Null
    foreach ($s in $sessions) {
        $item = New-Object System.Windows.Forms.ListViewItem($s.Title)
        $item.SubItems.Add($s.Folder) | Out-Null
        $item.SubItems.Add($s.Updated.ToString('d MMM yyyy, HH:mm')) | Out-Null
        $item.Tag = $s
        $lv.Items.Add($item) | Out-Null
    }
    $all.Tag = $lv
    $all.Add_CheckedChanged({ foreach ($i in $this.Tag.Items) { $i.Checked = $this.Checked } })
    $dlg.Controls.Add($lv)

    $lblTo          = New-Object System.Windows.Forms.Label
    $lblTo.Text     = 'Copy to'
    $lblTo.Location = New-Object System.Drawing.Point(16, 356)
    $lblTo.Size     = New-Object System.Drawing.Size(60, 22)
    $lblTo.Anchor   = 'Left,Bottom'
    $dlg.Controls.Add($lblTo)

    $combo               = New-Object System.Windows.Forms.ComboBox
    $combo.DropDownStyle = 'DropDownList'
    $combo.Location      = New-Object System.Drawing.Point(78, 352)
    $combo.Size          = New-Object System.Drawing.Size(220, 26)
    $combo.Anchor        = 'Left,Bottom'
    foreach ($t in $targets) { $combo.Items.Add($t.Name) | Out-Null }
    $combo.SelectedIndex = 0
    $dlg.Controls.Add($combo)

    $note           = New-Object System.Windows.Forms.Label
    $note.Text      = "The chat stays here too, and both copies continue one history, so finish in one before picking it up in the other. In another organization Claude can't use its earlier thinking: it shows a notice, and its next replies can be slower."
    $note.Font      = $fontSmall
    $note.ForeColor = $muted
    $note.Location  = New-Object System.Drawing.Point(16, 388)
    $note.Size      = New-Object System.Drawing.Size(652, 32)
    $note.Anchor    = 'Left,Right,Bottom'
    $dlg.Controls.Add($note)

    $ok              = New-Object System.Windows.Forms.Button
    $ok.Text         = 'Copy chats'
    $ok.Location     = New-Object System.Drawing.Point(480, 420)
    $ok.Size         = New-Object System.Drawing.Size(92, 32)
    $ok.Anchor       = 'Right,Bottom'
    $ok.DialogResult = 'OK'
    $dlg.Controls.Add($ok)

    $cancel              = New-Object System.Windows.Forms.Button
    $cancel.Text         = 'Cancel'
    $cancel.Location     = New-Object System.Drawing.Point(578, 420)
    $cancel.Size         = New-Object System.Drawing.Size(90, 32)
    $cancel.Anchor       = 'Right,Bottom'
    $cancel.DialogResult = 'Cancel'
    $dlg.Controls.Add($cancel)
    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    Set-WindowScale -Window $dlg -List $lv
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    $picked = @($lv.CheckedItems | ForEach-Object { $_.Tag })
    if ($picked.Count -eq 0) { return }
    $target = $targets[$combo.SelectedIndex]

    $store = Get-CodeSessionStore -Target $target
    if (-not $store) {
        Show-Message "'$($target.Name)' has not used Claude Code yet, so there is nowhere to put the chats.`n`nOpen it, sign in, visit the Code tab once, then try again." 'Not ready yet' | Out-Null
        return
    }
    $live = (Get-RunningProfileMap)[$target.Path.TrimEnd('\')]
    if ($live) {
        $go = Show-Message "'$($target.Name)' is open. It may only show the copied chats after you quit and reopen it.`n`nCopy anyway?" 'Account is open' 'YesNo' 'Question'
        if ($go -ne 'Yes') { return }
    }

    $copied = 0; $skipped = 0
    try {
        foreach ($s in $picked) {
            if ((Copy-CodeSession -Session $s -Store $store) -eq 'copied') { $copied++ } else { $skipped++ }
        }
    } catch {
        Show-Message $_.Exception.Message 'Transfer failed' 'OK' 'Error' | Out-Null
        return
    }

    $msg = "Copied $copied chat(s) to '$($target.Name)'."
    if ($skipped) { $msg += " $skipped were already there." }
    $statusLine.Text = $msg
    if ($copied -and -not $live) {
        if ((Show-Message "$msg`n`nOpen '$($target.Name)' now?" 'Chats copied' 'YesNo') -eq 'Yes') { Invoke-LaunchProfile -Target $target }
    } else {
        Show-Message $msg 'Chats copied' | Out-Null
    }
}

# ---- list interaction

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.ImageScalingSize = New-Object System.Drawing.Size((Get-ScaledPixels 16), (Get-ScaledPixels 16))
function Add-MenuItem {
    param($Menu, [string]$Text, [scriptblock]$OnClick, [string]$Keys)
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem($Text)
    if ($Keys) { $mi.ShortcutKeyDisplayString = $Keys }
    $mi.Add_Click($OnClick)
    $Menu.Items.Add($mi) | Out-Null
    return $mi
}
$miLaunch   = Add-MenuItem $menu 'Launch'                 { $btnLaunch.PerformClick() } 'Enter'
$miLaunch.Font = $fontBold
$miClose    = Add-MenuItem $menu 'Close'                  { Invoke-CloseProfile }
$null       = Add-MenuItem $menu 'Restart'                { Invoke-RestartProfile }
$null       = Add-MenuItem $menu 'Edit...'                { Invoke-EditProfile } 'F2'
$null       = Add-MenuItem $menu 'Add shortcuts'          { Invoke-AddShortcuts }
$null       = Add-MenuItem $menu 'Transfer Code chats...' { $btnTransfer.PerformClick() }
$null       = Add-MenuItem $menu 'Open folder'            { Invoke-OpenFolder }
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$miDelete   = Add-MenuItem $menu 'Delete'                 { Invoke-DeleteProfile } 'Del'
$menu.Add_Opening({
    $p = Get-SelectedProfile
    if (-not $p) { $_.Cancel = $true; return }
    $miLaunch.Text    = $(if ($p.Pid) { 'Switch to' } else { 'Launch' })
    $miClose.Enabled  = [bool]$p.Pid
    $miDelete.Enabled = -not $p.IsDefault
})
$listView.ContextMenuStrip = $menu

$btnLaunch.Add_Click({
    $p = Get-SelectedProfile
    if ($p) { Invoke-LaunchProfile -Target $p }
})
$btnNew.Add_Click({ Invoke-AddAccount })
$btnRename.Add_Click({ Invoke-EditProfile })
$btnShortcut.Add_Click({ Invoke-AddShortcuts })
$btnDelete.Add_Click({ Invoke-DeleteProfile })
$btnClose.Add_Click({ Invoke-CloseProfile })
$btnTransfer.Add_Click({
    $p = Get-SelectedProfile
    if ($p) { Show-TransferDialog -Source $p }
})

$listView.Add_SelectedIndexChanged({ Update-Buttons })
$listView.Add_DoubleClick({ $btnLaunch.PerformClick() })
$listView.Add_KeyDown({
    # Inside switch, $_ becomes the value being switched on, so keep the event args aside.
    $keyArgs = $_
    switch ($keyArgs.KeyCode) {
        'Enter'  { $btnLaunch.PerformClick() }
        'F2'     { Invoke-EditProfile }
        'Delete' { Invoke-DeleteProfile }
        'F5'     { Update-List -Force }
        default  { return }
    }
    $keyArgs.Handled = $true
})
$form.Add_KeyDown({
    if ($_.Control -and $_.KeyCode -eq 'N') { Invoke-AddAccount; $_.Handled = $true; return }
    # Ctrl+1 to Ctrl+9 open the accounts in list order (D1 is 49).
    $code = [int]$_.KeyCode
    if ($_.Control -and $code -ge 49 -and $code -le 57) {
        $n = $code - 49
        if ($n -lt $listView.Items.Count) { Invoke-LaunchProfile -Target $listView.Items[$n].Tag }
        $_.Handled = $true
    }
})

# ---- tray

$notify         = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon    = $appIcon
$notify.Text    = 'Claude Profile Switcher'
$trayMenu       = New-Object System.Windows.Forms.ContextMenuStrip
$trayMenu.ImageScalingSize = New-Object System.Drawing.Size((Get-ScaledPixels 16), (Get-ScaledPixels 16))
$notify.ContextMenuStrip = $trayMenu

function Show-Switcher {
    $form.Show()
    if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }
    # Forced explicitly because a hidden show state can arrive through STARTUPINFO.
    [Native.WinApi]::ShowWindow($form.Handle, $SW_SHOWNORMAL) | Out-Null
    [Native.WinApi]::SetForegroundWindow($form.Handle) | Out-Null
    $form.Activate()
    Update-List
}

function Exit-Switcher {
    $script:ExitRequested = $true
    $notify.Visible = $false
    [System.Windows.Forms.Application]::Exit()
}

$trayMenu.Add_Opening({
    $trayMenu.Items.Clear()
    $profiles = @(Get-ProfileList)
    foreach ($p in $profiles) {
        $mi       = New-Object System.Windows.Forms.ToolStripMenuItem($p.Name)
        $mi.Image = $images.Images[(Get-ProfileImageKey -Target $p)]
        # Next to an icon a check mark is barely visible, so open accounts are spelled out.
        if ($p.Pid) { $mi.Font = $fontBold; $mi.ShortcutKeyDisplayString = 'open' }
        $mi.Tag   = $p
        $mi.Add_Click({ Invoke-LaunchProfile -Target $this.Tag })
        $trayMenu.Items.Add($mi) | Out-Null
    }
    # One click still switches; closing is two, under its own entry, so it cannot be hit
    # by mistake.
    $openOnes = @($profiles | Where-Object { $_.Pid })
    if ($openOnes.Count) {
        $closeMenu = New-Object System.Windows.Forms.ToolStripMenuItem('Close')
        foreach ($p in $openOnes) {
            $ci     = New-Object System.Windows.Forms.ToolStripMenuItem($p.Name)
            $ci.Tag = $p
            $ci.Add_Click({ Invoke-CloseProfile -Target $this.Tag })
            $closeMenu.DropDownItems.Add($ci) | Out-Null
        }
        if ($openOnes.Count -gt 1) {
            $closeMenu.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
            $all     = New-Object System.Windows.Forms.ToolStripMenuItem('Close all')
            $all.Tag = $openOnes
            $all.Add_Click({ foreach ($p in $this.Tag) { Invoke-CloseProfile -Target $p } })
            $closeMenu.DropDownItems.Add($all) | Out-Null
        }
        $trayMenu.Items.Add($closeMenu) | Out-Null
    }
    $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
    $null = Add-MenuItem $trayMenu 'Add account...' { Invoke-AddAccount }
    $null = Add-MenuItem $trayMenu 'Open switcher' { Show-Switcher }
    $boot = Add-MenuItem $trayMenu 'Start with Windows' {
        $lnk = Get-StartupShortcutPath
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
        else { New-SwitcherShortcut -Directory (Split-Path $lnk -Parent) -StartInTray | Out-Null }
    }
    $boot.Checked = (Test-Path -LiteralPath (Get-StartupShortcutPath))
    $route = Add-MenuItem $trayMenu 'Send sign-ins to the right account' { Switch-SignInRouting }
    $route.Checked = (Test-SignInRoutingOn)
    $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
    $upd = Add-MenuItem $trayMenu $(if ($script:UpdateAvailable) { "Update to $($script:UpdateAvailable)..." } else { 'Check for updates...' }) { Invoke-UpdateSwitcher }
    if ($script:UpdateAvailable) { $upd.Font = $fontBold }
    $null = Add-MenuItem $trayMenu 'Copy diagnostics' { Invoke-CopyDiagnostics }
    $null = Add-MenuItem $trayMenu 'Uninstall...' { Invoke-UninstallSwitcher }
    $null = Add-MenuItem $trayMenu 'Exit' { Exit-Switcher }
    $_.Cancel = $false
})
$notify.Add_MouseClick({ if ($_.Button -eq 'Left') { Show-Switcher } })

$form.Add_FormClosing({
    if (-not $script:ExitRequested -and $_.CloseReason -eq 'UserClosing' -and $chkTray.Checked) {
        $_.Cancel = $true
        $form.Hide()
        if (-not (Get-Setting 'TrayHintShown')) {
            $notify.ShowBalloonTip(4000, 'Still here', 'The switcher is in the notification area. Right-click it to switch accounts or exit.', 'Info')
            Set-Setting 'TrayHintShown' $true
        }
    }
})
$form.Add_FormClosed({ if (-not $script:ExitRequested) { Exit-Switcher } })

# Status only matters while someone is looking. The tray menu reads it fresh on open.
$refresh = New-Object System.Windows.Forms.Timer
$refresh.Interval = 5000
$refresh.Add_Tick({ Update-List })
$form.Add_VisibleChanged({ if ($form.Visible) { $refresh.Start() } else { $refresh.Stop() } })

$signalTimer = New-Object System.Windows.Forms.Timer
$signalTimer.Interval = 250
$signalTimer.Add_Tick({ if ($script:ShowSignal.WaitOne(0)) { Show-Switcher } })
$signalTimer.Start()

# Fast, for about 25 s after the switcher launches a profile, so the window is tagged
# before it is shown and its taskbar button is created with the right identity.
$watchTimer = New-Object System.Windows.Forms.Timer
$watchTimer.Interval = 150
$watchTimer.Add_Tick({
    for ($i = $script:IdentityWatches.Count - 1; $i -ge 0; $i--) {
        $finished = $true
        try { $finished = Step-IdentityWatch -Watch $script:IdentityWatches[$i] } catch { }
        if ($finished) { $script:IdentityWatches.RemoveAt($i) }
    }
    if ($script:IdentityWatches.Count -eq 0) { $watchTimer.Stop() }
})

# Slow, for profiles started some other way: a shortcut, or Claude restarting itself.
# A full pass asks WMI, so it only runs while the set of Claude processes has changed in
# the last 30 s. The first tick always counts as a change, which tags what is already open.
$script:ClaudeProcessSet  = $null
$script:IdentityPassUntil = [datetime]::MinValue
$identityTimer = New-Object System.Windows.Forms.Timer
$identityTimer.Interval = 4000
$identityTimer.Add_Tick({
    $now = (@(Get-Process -Name Claude -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) | Sort-Object) -join ','
    if ($now -ne $script:ClaudeProcessSet) { $script:ClaudeProcessSet = $now; $script:IdentityPassUntil = (Get-Date).AddSeconds(30) }
    if ((Get-Date) -lt $script:IdentityPassUntil) { try { Update-RunningProfileIdentity } catch { } }
})
$identityTimer.Start()

# Claude rewrites the claude:// key every time an account starts. Two registry reads per
# tick; anything is written only when the handler has actually been lost.
$routerTimer = New-Object System.Windows.Forms.Timer
$routerTimer.Interval = 5000
$routerTimer.Add_Tick({
    if ((Test-SignInRoutingOn) -and -not (Test-RouterRegistered)) {
        try { Register-SignInRouter; Write-RouterLog 'Took the claude:// handler back.' } catch { }
    }
})
$routerTimer.Start()

# Once a day, in a process of its own, unless UpdateCheck is false. The first look comes
# 20 s after start; the result file is read every minute after that.
$updateTimer = New-Object System.Windows.Forms.Timer
$updateTimer.Interval = 20000
$updateTimer.Add_Tick({
    $updateTimer.Interval = 60000
    if ((Get-Setting 'UpdateCheck') -ne $false) {
        $due  = $true
        $last = Get-Setting 'LastUpdateCheck'
        if ($last) { try { $due = ([datetime]$last) -lt (Get-Date).AddHours(-24) } catch { } }
        if ($due) { try { Start-UpdateCheck } catch { } }
    }
    $before = $script:UpdateAvailable
    Read-UpdateInfo
    if ($script:UpdateAvailable -and $script:UpdateAvailable -ne $before) {
        Update-List -Force
        try { $notify.ShowBalloonTip(5000, 'Update available', "Claude Profile Switcher $($script:UpdateAvailable) is out. Right-click the tray icon to install it.", 'Info') } catch { }
    }
})
$updateTimer.Start()

# Left behind by -Revert while the router was still the Default apps choice. Once the user
# has picked something else, nothing points at it any more.
if (-not (Test-SignInRoutingOn) -and (Test-Path -LiteralPath (Get-RouterRegistryPath).ProgId)) {
    try { if ((Get-LinkHandlerProgId) -ne $script:RouterProgId) { Unregister-SignInRouter | Out-Null } } catch { }
}

$script:ExitRequested = $false
Read-UpdateInfo
$notify.Visible = $true
Update-List -Force
if (-not $Tray) { Show-Switcher }
try {
    [System.Windows.Forms.Application]::Run()
} finally {
    $notify.Visible = $false
    $notify.Dispose()
    try { $script:InstanceMutex.ReleaseMutex() } catch { }
    if ($script:RestartAfterExit) { try { Start-SwitcherWindow } catch { } }
}
