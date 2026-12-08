# tools/nightly/Accept-NightlyRed.ps1 - ACCEPT ONE KNOWN RED INTO THE NIGHTLY NET'S ACCEPTED SET (T-0562, M 2026-12-03).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\nightly\Accept-NightlyRed.ps1 -Repo OWNER/REPO -Unit <unit id> -Task T-NNNN
#       -By <lane letter> -Reason <text> [-WorkRoot <dir>] [-MutexName <name>]
#
# WHY. The postmerge-net commit status is success only when every red unit is a KNOWN one. GitHub keeps only the newest status of a
# sha, so a red that was failure last night must not turn into success tonight merely because it is "still red". A unit enters the
# accepted set only by this explicit act (or by the one-time seed of the first night after the set came in), and each entry keeps who,
# when (UTC), the task that owns the red and why: nothing ever adds a unit by itself, and the report lists each accepted red with its task.
#
# WHAT IT REFUSES, writing nothing: a missing or malformed field (-Repo OWNER/REPO, -Task T-NNNN, -By a lane letter or name, -Reason one
# line of plain text up to 200 characters), a repo with no saved state, a state that cannot be read, a unit that is not red in the last
# saved verdicts, a state with no accepted set yet (the seed comes first), a unit already accepted, and a night that is running
# (the net's own lock is held). It writes through core Write-HordeNightlyStateFile, the same temp-file-then-move the net uses.
# Exit: 0 accepted, 2 refused, 5 the net holds its lock. Windows PowerShell 5.1 or 7. ASCII only.
param(
    [string]$Repo = "",
    [string]$Unit = "",
    [string]$Task = "",
    [string]$By = "",
    [string]$Reason = "",
    [string]$WorkRoot = "",
    [string]$MutexName = "Global\HordeNightlyNet"
)
$ErrorActionPreference = "Stop"
. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) "core\NightlyNet.ps1")

function Stop-Accept {
    param([string]$Why, [int]$Code = 2)
    Write-Host ("not accepted: " + $Why)
    exit $Code
}

if ($Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Stop-Accept "-Repo must be OWNER/REPO" }
if ($WorkRoot -eq "") { $WorkRoot = Join-Path (Join-Path $env:LOCALAPPDATA "horde") "nightly" }
$statePath = Join-Path (Join-Path $WorkRoot ($Repo -replace '/', '__')) "state.json"
if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) { Stop-Accept ("there is no saved state for " + $Repo + " at " + $statePath) }
$at = [datetime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
$mutex = $null; $held = $false
try {
    $mutex = New-Object System.Threading.Mutex($false, $MutexName)
    try { $held = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) { Stop-Accept "the nightly net holds the lock (a night is running): try again when it is over" 5 }
    $state = $null
    try { $state = Read-HordeNightlyStateFile -Path $statePath -Strict } catch { Stop-Accept ("the saved state cannot be read: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))) }
    $res = Add-HordeNightlyAcceptedRed -State $state -Unit $Unit -Task $Task -By $By -Reason $Reason -At $at
    if (-not $res.ok) { Stop-Accept $res.why }
    Write-HordeNightlyStateFile -Path $statePath -State $res.state
    Write-Host ("accepted: " + $Unit + " in " + $Repo + " is a known red owned by " + $Task + ", accepted by " + $By + " at " + $at)
    exit 0
} finally {
    if ($held -and $null -ne $mutex) { try { $mutex.ReleaseMutex() } catch { } }
    if ($null -ne $mutex) { try { $mutex.Dispose() } catch { } }
}
