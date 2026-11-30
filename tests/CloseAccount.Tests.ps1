$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'ClaudeSwitcher.ps1'
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($name in @('Stop-ProcessGroup', 'Get-ClaudeProcessFamily')) {
    $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
    if (-not $node) { throw "Missing function: $name" }
    . ([scriptblock]::Create($node.Extent.Text))
}
function Assert($condition, $message) { if (-not $condition) { throw $message } }
$engine = (Get-Process -Id $PID).Path

# Ending a process that has no window to close politely: it is ended and waited for.
$child = Start-Process -FilePath $engine -ArgumentList '-NoProfile', '-Command', 'Start-Sleep 120' -PassThru -WindowStyle Hidden
try {
    Assert (-not $child.HasExited) 'Stand-in process did not start'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $left = @(Stop-ProcessGroup -ProcessIds @($child.Id) -MainProcessId $child.Id -GraceSeconds 1)
    Assert ($left.Count -eq 0) 'An ended process was reported as still running'
    Assert ($child.HasExited) 'Process still running after Stop-ProcessGroup'
    Assert ($sw.Elapsed.TotalSeconds -lt 20) "Stopping took $([int]$sw.Elapsed.TotalSeconds) s"
    # A process that is already gone is not an error.
    Stop-ProcessGroup -ProcessIds @($child.Id) -MainProcessId $child.Id -GraceSeconds 1
} finally {
    if (-not $child.HasExited) { Stop-Process -Id $child.Id -Force -ErrorAction SilentlyContinue }
}

# Windows refusing to end a process (an elevated Claude): Stop-Process fails, and the
# survivor is reported back instead of being taken for closed.
$child = Start-Process -FilePath $engine -ArgumentList '-NoProfile', '-Command', 'Start-Sleep 120' -PassThru -WindowStyle Hidden
try {
    function Stop-Process { param($Id, [switch]$Force, $ErrorAction) throw 'Access is denied' }
    $left = @(Stop-ProcessGroup -ProcessIds @($child.Id) -MainProcessId $child.Id -GraceSeconds 1)
    Remove-Item Function:\Stop-Process
    Assert ($left.Count -eq 1 -and $left[0] -eq $child.Id) "A process that would not end was not reported: $($left -join ',')"
} finally {
    if (Test-Path Function:\Stop-Process) { Remove-Item Function:\Stop-Process }
    if (-not $child.HasExited) { Microsoft.PowerShell.Management\Stop-Process -Id $child.Id -Force -ErrorAction SilentlyContinue }
}

# The family of a process with no Claude.exe children is the process alone.
$family = @(Get-ClaudeProcessFamily -MainProcessId $PID)
Assert ($family.Count -eq 1 -and $family[0] -eq $PID) "Unexpected family: $($family -join ',')"

# Which account each running Claude belongs to: what Close, Restart and Delete look up.
foreach ($name in @('Get-DesktopExePattern', 'Get-RunningProfileMap')) {
    $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)
    if (-not $node) { throw "Missing function: $name" }
    . ([scriptblock]::Create($node.Extent.Text))
}
# Store build: any version of the same package counts, so a copy still on the old build
# after an update is found too. The Claude Code CLI, also claude.exe, never does.
$apps = 'C:\Program Files\WindowsApps'
$script:ClaudeApp = [pscustomobject]@{ Kind = 'Msix' }
$script:ClaudeExe = "$apps\Claude_1.2.3.0_x64__pub123\app\Claude.exe"
$pattern = Get-DesktopExePattern
Assert ("$apps\Claude_1.2.4.0_x64__pub123\app\Claude.exe" -match $pattern) 'Another version of the package not matched'
Assert ("$apps\Claude_1.2.3.0_x64__other\app\Claude.exe" -notmatch $pattern) 'Another publisher matched'
Assert ('C:\Users\me\.local\bin\claude.exe' -notmatch $pattern) 'The Claude Code CLI matched'
# Installer build: the versioned app-* folder may change under a running copy.
$script:ClaudeApp = [pscustomobject]@{ Kind = 'Classic' }
$script:ClaudeExe = 'C:\Users\me\AppData\Local\AnthropicClaude\app-1.0.0\Claude.exe'
Assert ('C:\Users\me\AppData\Local\AnthropicClaude\app-1.0.1\Claude.exe' -match (Get-DesktopExePattern)) 'Another app-* folder not matched'

$exe = $script:ClaudeExe
$script:DefaultProfilePath = 'C:\Users\me\AppData\Roaming\Claude'
$script:Procs = @(
    [pscustomobject]@{ ProcessId = 1; ExecutablePath = $exe; CommandLine = "`"$exe`"" },
    [pscustomobject]@{ ProcessId = 2; ExecutablePath = $exe; CommandLine = "`"$exe`" --user-data-dir=`"C:\Users\John Doe\AppData\Local\ClaudeProfile-Work`" --x" },
    [pscustomobject]@{ ProcessId = 3; ExecutablePath = $exe; CommandLine = "`"$exe`" --type=renderer --user-data-dir=`"C:\Users\John Doe\AppData\Local\ClaudeProfile-Work`"" },
    [pscustomobject]@{ ProcessId = 4; ExecutablePath = $exe; CommandLine = "`"$exe`" --user-data-dir=C:\p\ClaudeProfile-B\" },
    [pscustomobject]@{ ProcessId = 5; ExecutablePath = 'C:\Users\me\.local\bin\claude.exe'; CommandLine = 'claude --user-data-dir=C:\p\ClaudeProfile-C' },
    [pscustomobject]@{ ProcessId = 6; ExecutablePath = $exe; CommandLine = "`"$exe`" --user-data-dir=C:\p\ClaudeProfile-B" })
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) $script:Procs }
$map = Get-RunningProfileMap
Remove-Item Function:\Get-CimInstance
Assert ($map.Count -eq 3) "Unexpected accounts: $($map.Keys -join ', ')"
Assert ($map[$script:DefaultProfilePath] -eq 1) 'Default (no --user-data-dir) not found'
Assert ($map['c:\users\john doe\appdata\local\claudeprofile-work'] -eq 2) 'Quoted path with a space not found, or not case-insensitively'
Assert ($map['C:\p\ClaudeProfile-B'] -eq 4) 'Unquoted path with a trailing backslash not found, or not the first process'
Assert (-not $map.ContainsKey('C:\p\ClaudeProfile-C')) 'The Claude Code CLI taken for an account'

# -Version answers before the script looks for Claude, so it works anywhere.
$out = & $engine -NoProfile -ExecutionPolicy Bypass -File $source -Version 2>&1
Assert ("$out" -match '^\d+\.\d+\.\d+\S*$') "Unexpected -Version output: $out"

Write-Output 'PASS: stand-in process ended and waited for, refused termination reported, already-gone process tolerated, process family, -Version without Claude.'
