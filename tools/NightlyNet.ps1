# tools/NightlyNet.ps1 - THE NIGHTLY NET: one run per repo covers the whole day's merges. T-0331.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\NightlyNet.ps1 [-Repos <spec>,<spec>] [-Plan] [-NoTell]
#       [-Only <fragments>] [-Limit <n>] [-WorkRoot <dir>] [-HordeScript <horde.ps1>] [-SlotWaitSeconds 900]
#       [-RunSeconds 1500] [-LongRunSeconds 3600] [-BisectReserveMinutes 30] [-MaxBisectRuns 40] [-Target M]
#       [-MinFreeGB 4.5] [-MinCommitHeadroomGB 2] [-ShortSlotWaitSeconds 120] [-NoCloseApps] [-AppCloseWaitSeconds 60]
#       [-AppRetryMinutes 15] [-MinFitSeconds 600] [-ProbesFile <json, for the suite>]
#       [-StatusTokenDir <dir>] [-StatusSender <script, for the suite>] [-StatusApiBase <url, for the suite>] [-MeterCli <fleet-metrics/cli.mjs, for the suite>]
#       [-NoSpawnTiming] [-SpawnerScript <script taking -Exe -ArgList and returning milliseconds, for the suite>]
#   -Repos entries are OWNER/REPO:KIND:BRANCH, KIND horde (PowerShell suites, in both shells, and the repo-wide guards)
#   or pytest (the whole pytest run, plus the critical flake8 classes). The default is horde first, then the
#   Orahvision-Universal repo, then the OrahVision/installer repo (T-0564). Run order is fewest units first, so the installer's 2 units
#   run before horde's ~488 and the night's cutoff falls on horde. -VenvRepos names the repos whose python is a venv of their own (default: the installer).
#
# THE COMMIT STATUS (T-0562). When a night ran to its report, it posts ONE GitHub commit status per repo on the sha it
#   tested, context "postmerge-net", state success, failure or error (core Get-HordeNightlyCommitStatus: success only for a
#   complete night with no newly red unit, failure for any newly red unit, error when the night proves nothing), with the
#   counts and the report's file name in its description. It is posted after the night's work and before the tell, and the
#   report says what was posted. The automated release gate reads it. A MISSING TOKEN POSTS NOTHING, with one log line and
#   one report line naming the repo ("no status token: no commit status posted"): the release gate treats a missing status
#   as a fail, so a night without a token can never look like a pass. The token is read from a FILE only, in -StatusTokenDir
#   (default %LOCALAPPDATA%\horde\secrets): github-status.<owner in lower case>.token first (a fine-grained token covers one
#   owner), else github-status.token. It is never printed, logged or put in the report, and a failed post is cut to its HTTP
#   status and message. A post that fails never fails the night. A refused (outside the window), busy (lock held) or failed
#   night, -Plan, a person's -Only or -Limit run, and a suite run (-AtTime or -HeavySlotScript) post nothing; a suite run
#   may pass -StatusSender, a script taking -Uri -Headers -Body -TimeoutSeconds, which stands in for GitHub.
#
# THE FOUNDER'S RULE (2026-10-22). Merges no longer wait for test runs during the day. This run is the one
# test run of the day: it covers every merge since the last one and reports to M by 07:30 EDT, naming the
# merge behind each NEW red. core/NightlyNet.ps1 holds what it decides (and is tested); this file is what it does.
#
# THE NIGHT. It starts at 22:00 or later and everything is over by 07:30 (a run is never started if it could
# end after 07:15, which leaves -ReportReserveMinutes for the report and the tell); started outside the window it refuses
# with exit 4 and runs nothing, after telling M (T-0397: a refused start is never silent; the schedule is
# tools/nightly/Register-NightlyTask.ps1, wall-clock time with no offset). Every run goes through
# tools/HeavySlot.ps1 in slot runs of -RunSeconds (at most 1800) and a SHORT -SlotWaitSeconds (default 900: a
# lane that waits is said unrun, it never queues for hours, 2026-10-22), so the slot is free between runs. HeavySlot
# itself waits for idle-or-night, which holds all night. THIS FILE REGISTERS NOTHING: whoever owns the
# schedule starts it at 22:00 (execution time limit 10.5 hours: elapsed time, so the fall-back night's 25 hours still reach 07:30 plus the report reserve).
#
# MEMORY (2026-10-24, after the night of 2026-10-23 ran 0 of 484 horde units: every gate waited its full 900 s for
# 4.5 GB free on a box that had 1.1 to 2.5 GB all night):
#   - ONE floor for every unit and the guards, -MinFreeGB (default 4.5 GB, the founder's 15 percent of this box), so
#     it changes in one place; plus -MinCommitHeadroomGB (2 GB) of commit limit less commit charge (52.3 of 54.8 GB
#     was committed that night);
#   - FAIL FAST: after one gate gives up on memory, later gates wait -ShortSlotWaitSeconds (120) until one gets its
#     memory, then -SlotWaitSeconds again (core Update-HordeNightlyMemoryShort); the night-start check uses the wait
#     in force;
#   - the repos run FEWEST UNITS FIRST (core Get-HordeNightlyRepoOrder), so a small repo is never starved by horde;
#   - a gate that gives up lists the top 8 process groups by working set in its .gate file, and the report names the
#     top 3 of the last give-up.
# NIGHT FLOORS (founder's YES, 2026-10-26, after 2026-10-25 ran 0 of 462 units again): inside 22:00 to 08:00 (whole hours; the window ends 07:30) a gate
#   is given its repo kind's night floor (core Get-HordeNightlyNightFloors, the one place they are set: horde units and
#   the guards 1 GB free, the pytest run 2.5 GB free, 1 GB commit headroom for both); -MinFreeGB and
#   -MinCommitHeadroomGB stay the floor outside those hours. HeavySlot's own defaults and its other callers are untouched.
# THE APP CLOSER (founder's order, 2026-10-26; tools/nightly/AppCloser.ps1 says exactly what and how): once a night,
#   before the first unit and only when the PC has been idle 10 minutes (else again every -AppRetryMinutes until the
#   suite cutoff), the named desktop apps are asked to close; three tray apps are then fully quit. -NoCloseApps closes
#   nothing; -Plan lists what it would close. A run given -AtTime or -HeavySlotScript (a suite) never closes anything.
# THE SUITE PHASE starts a unit while its slot wait still ends before the suite cutoff, with a run limit that ends by the
#   run cutoff: -RunSeconds, or near the end what is left if at least -MinFitSeconds (core Get-HordeNightlySuiteRunSeconds).
#   The old rule kept the last 1620 s of the phase idle. The bisect reserve is kept only when a repo has a merge to bisect.
#
# NEEDS (2026-10-27): a horde suite may declare in its header what the night must have for it to mean anything
#   ("# nightly-needs: symlink"; core Read-HordeNightlyNeeds). The needs are probed ONCE a night (tools/nightly/Probes.ps1:
#   a symbolic link really made, the token's elevation, a working WSL distro list, a named wezfleet checkout) and a unit
#   whose need is not met is SKIPPED with the reason: not run, not red, never green, one report line per reason.
#
# EACH REPO, in three phases over all repos (phase 1 may use the night up to 07:30 minus -BisectReserveMinutes):
#   1. own clone at origin/<branch>; the day's merges (first-parent, since the last run's tip, labelled from
#      HORDE_HOME\merge\guards-owed.jsonl when present); the guards (horde: `horde merge -RunOwed -Json`, which this
#      file calls and never reimplements; a horde without the verb answers "could not run", never green) and the
#      full suite, every unit a verdict; compared with last night's (state.json): NEWLY RED = red now, green then.
#   2. for each newly red unit, a bisect over the day's merges only (first-parent), running only that unit
#      (a failing suite file in its shell, or a pytest node), tip first (a red that is not red twice is flaky).
#   3. one report to M: wezfleet tell M -Kind report -MessageFile <file>; the body has no double quote, semicolon
#      or angle bracket (core/NightlyNet.ps1, ConvertTo-HordeNightlyText). The same text is kept in the report folder.
# The state moves forward only for units that ran, and the tip only when the whole night's units ran, so a
# short night widens tomorrow's range instead of losing a merge. It is saved whether or not the tell got through;
# findings M was not told stay pending in state.json and every report re-lists them until one is told.
#
# A RETRY RESUMES THE NIGHT (T-0600). Night 2026-12-10 a restart at 00:59 made the 01:00 retry start the whole night over in a new
#   run folder (39 minutes of Universal again, horde from the top, 252 of 489 units by the cutoff). Now each unit that FINISHED at the
#   tip (green or red; the gate released with its exit, the verdict was decided, its log is in the run folder) gets one line in that
#   run folder's finished.jsonl (night label, repo, tip, unit, verdict, log file; pytest-all also its red nodes). A run of the SAME
#   night label, repo and tip takes those units as done, with their real verdicts, runs only the rest and says in the report how
#   many it carried over and from which run folder. A unit with no such line (the PC died in it, it hung, its gate ran nothing, its exit was the wrapper's own) runs
#   again; a record whose log file is gone, a moved tip or another night date carries nothing. Bisect steps are never recorded.
#
# SPAWN TIMING (T-0611): once a night, before the units, 20 bare spawns (-NoProfile -Command exit) and 5 horde help spawns per shell (powershell, pwsh;
#   a missing shell is said missing) give one line, MEDIAN AND P90 in ms per shell and kind plus the Windows build (CurrentBuild.UBR), in nightly.log and the
#   report. About 20 s, stopped at a 30 s budget and said partial. A measurement only: a failure is one log line and the night goes on. -NoSpawnTiming skips it; a suite run (-AtTime or
#   -HeavySlotScript) times nothing unless it brings -SpawnerScript, a stand-in that starts no process (core Get-HordeNightlySpawnTiming).
# Exit: 0 reported, 5 another run holds the lock (M is told), 3 the tell failed (the report is in the report folder, its findings pending in state.json), 4 outside
# the night window, 1 an error (or a state that could not be saved).
# -Plan runs nothing: it prints the window, the repos, the merges since the last run and the units it would run.
# Windows PowerShell 5.1. ASCII only.
param(
    [string[]]$Repos = @("YedPool/horde:horde:main", "OrahVision/Orahvision-Universal:pytest:master", "OrahVision/installer:pytest:main"),
    [string[]]$VenvRepos = @("OrahVision/installer"),
    [string]$WorkRoot = "",
    [string]$HordeScript = "",
    [string]$Target = "M",
    [string]$TellProgram = "wezfleet",
    [string[]]$Only = @(),
    [int]$Limit = 0,
    [int]$SlotWaitSeconds = 900,
    [ValidateRange(0, 900)][int]$ShortSlotWaitSeconds = 120,
    [ValidateRange(0, 64)][double]$MinFreeGB = 4.5,
    [ValidateRange(0, 64)][double]$MinCommitHeadroomGB = 2,
    [string]$HeavySlotScript = "",
    [ValidateRange(60, 1800)][int]$RunSeconds = 1500,
    [ValidateRange(60, 7200)][int]$LongRunSeconds = 3600,
    [ValidateRange(60, 1800)][int]$MinFitSeconds = 600,
    # 30 (M, 2026-11-06): clean nights of 464 units ran from about 22:20 to 05:15, so 476 need about 05:30. A 90-minute reserve
    # ended the suite phase at 04:45, about 89 percent of the units, under the coverage floor. Bisects get less for it.
    [int]$BisectReserveMinutes = 30,
    [ValidateRange(0, 100)][int]$CoverageFloorPercent = 90,
    [int]$MaxBisectRuns = 40,
    [ValidateRange(0, 120)][int]$ReportReserveMinutes = 15,
    [ValidateRange(0, 900)][int]$TellRetrySeconds = 120,
    [ValidateRange(100, 100000)][int]$MailLimit = 6000,
    [ValidateRange(30, 3600)][int]$GitSeconds = 900,
    [string]$MutexName = "Global\HordeNightlyNet",
    [string]$NetClaimName = "",
    [string]$AtTime = "",
    [ValidateRange(0, 600)][int]$AppCloseWaitSeconds = 60,
    [ValidateRange(1, 120)][int]$AppRetryMinutes = 15,
    [string]$ChromeUserData = "",
    [string]$ProbesFile = "",
    [string]$StatusTokenDir = "",
    [string]$StatusSender = "",
    [string]$StatusApiBase = "https://api.github.com",
    [string]$MeterCli = "",
    [string]$SpawnerScript = "",
    [switch]$NoSpawnTiming,
    [switch]$NoCloseApps,
    [switch]$Plan,
    [switch]$NoTell
)
$ErrorActionPreference = "Stop"
# A git credential prompt must fail the clone, not hang the night (T-0331 N8): GIT_TERMINAL_PROMPT stops git's own
# prompt, and GCM_INTERACTIVE stops Git Credential Manager's window, which the first alone does not (review of PR 380,
# finding 4: the pytest repo is private, and an expired token could open a dialog in the task's session and wait).
$env:GIT_TERMINAL_PROMPT = "0"
$env:GCM_INTERACTIVE = "never"
. (Join-Path (Split-Path -Parent $PSScriptRoot) "core\NightlyNet.ps1")
. (Join-Path (Split-Path -Parent $PSScriptRoot) "core\Home.ps1")
. (Join-Path (Split-Path -Parent $PSScriptRoot) "core\IdleState.ps1")
. (Join-Path $PSScriptRoot "nightly\AppCloser.ps1")
. (Join-Path $PSScriptRoot "nightly\Probes.ps1")

# powershell -File hands a comma list over as ONE string: split it here.
$Repos = @($Repos | ForEach-Object { $_ -split "," } | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_.Trim() })
$VenvRepos = @($VenvRepos | ForEach-Object { $_ -split "," } | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_.Trim() })
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_.Trim() })
# A run asked for a subset is not a thin night, so a person's -Only or -Limit run neither exits 6 nor alarms the morning.
if (@($Only).Count -gt 0 -or $Limit -gt 0) { $CoverageFloorPercent = 0 }
if ($WorkRoot -eq "") { $WorkRoot = Join-Path (Join-Path $env:LOCALAPPDATA "horde") "nightly" }
if ($HordeScript -eq "") { $HordeScript = Join-Path (Split-Path -Parent $PSScriptRoot) "horde.ps1" }
# -HeavySlotScript is for the suite: a stand-in gate, so a whole night can be driven with no real slot or memory.
# The folder of the commit-status token files (T-0562): read by name only, never listed or printed.
if ($StatusTokenDir -eq "") { $StatusTokenDir = Join-Path (Join-Path $env:LOCALAPPDATA "horde") "secrets" }
$HeavySlot = $(if ($HeavySlotScript -ne "") { $HeavySlotScript } else { Join-Path $PSScriptRoot "HeavySlot.ps1" })
$Inv = [System.Globalization.CultureInfo]::InvariantCulture
# The night's memory state: short on memory after a give-up (core Update-HordeNightlyMemoryShort), how many gates
# gave up on memory, and the holders the last of them listed.
$script:MemoryShort = $false
$script:MemoryGiveUps = 0
$script:MemoryHolders = @()
# A gate got its memory after a give-up: the units sent back on MEMORY are tried again at once (T-0514 a), not after
# every repo's first pass. Nights 11-20 to 11-22 Universal pytest-all's memory give-up waited behind horde's 480 units.
# The highest floor a gate RAN at since the last memory give-up: a unit is tried again only once memory at least its
# own floor was had (a horde gate at 1 GB says nothing of pytest's 2.5 GB; trying then would spend its only second
# try on another full wait).
$script:MemoryBack = [pscustomobject]@{ freeGB = 0.0; commitGB = 0.0 }
# Every repo's context, for those early second tries (set before the first pass).
$script:NightCtxs = @()
# The app closer's night: acted or given up (done), when to try next, how many tries, its report lines.
$script:AppCloser = @{ done = $false; nextTry = [datetime]::MinValue; tries = 0; lines = @() }
# The night's probe answers (tools/nightly/Probes.ps1), asked once, the first time a unit declares a need.
$script:NightProbes = $null
$WrapDir = Join-Path $PSScriptRoot "nightly"
$Ps51 = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
# -AtTime is for the suite: the time to act as now (the window, the cutoff, the date), so it can drive the paths before
# any run outside the night.
$now = $(if ($AtTime -ne "") { [datetime]::Parse($AtTime, [System.Globalization.CultureInfo]::InvariantCulture) } else { Get-Date })
# The night's label (core Get-HordeNightlyNightLabel): the date it BEGAN, shared with the watcher. A start at 01:00 is the
# night of yesterday's date; the cutoff, the window and the memory floors read the clock itself and are unaffected.
$Date = Get-HordeNightlyNightLabel -Time $now
$ReportDir = Join-Path $WorkRoot "reports"
$RunDir = Join-Path (Join-Path $WorkRoot "runs") (Get-Date).ToString("yyyyMMdd-HHmmss")
$LogFile = Join-Path $WorkRoot "nightly.log"
$StopFile = Join-Path $WorkRoot "STOP"
$Shells = @("ps51", "pwsh7")

function Write-NightlyNetLine {
    param([string]$Line)
    $l = (Get-Date).ToString("s") + " " + ($Line -replace "[^\x20-\x7E]", "?")
    try { Add-Content -LiteralPath $LogFile -Value $l -Encoding Ascii -ErrorAction Stop } catch { }
    Write-Host $l
}

function Read-NightlyLog {
    # Logs a 5.1 redirect wrote may be UTF-16: decode by the byte order mark.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return "" }
    $b = [System.IO.File]::ReadAllBytes($Path)
    if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return [System.Text.Encoding]::Unicode.GetString($b) }
    return ([System.Text.Encoding]::UTF8.GetString($b) -replace "`0", "")
}

function Invoke-NightlyGit {
    # git in a tree; a non-zero exit throws unless -AllowFail. The result is an array, but PowerShell unrolls a one-element
    # array on return: callers that index it or count it wrap the call in @( ).
    param([string]$Tree, [string[]]$GitArgs, [switch]$AllowFail)
    $o = & git.exe -C $Tree @GitArgs
    $code = $LASTEXITCODE
    if ($code -ne 0 -and -not $AllowFail) { throw ("git " + ($GitArgs -join " ") + " failed with exit " + $code) }
    return @($o | ForEach-Object { "" + $_ })
}

function Invoke-NightlyNetGit {
    # clone and fetch reach the network: each is time-boxed (-GitSeconds) and may never prompt (review of PR 380, finding 4).
    param([string[]]$GitArgs, [string]$What)
    $git = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $r = Invoke-HordeNightlyProcess -FilePath $git -ArgumentList (@("-c", "credential.interactive=never") + @($GitArgs)) -TimeoutSeconds $GitSeconds
    if ($r.timedOut) { throw ($What + " ran past " + $GitSeconds + " s and was ended") }
    if ($r.code -ne 0) { throw ($What + " failed with exit " + $r.code) }
}

function Get-NightlySlotWait {
    # The slot wait in force now: the short one while the night is short on memory.
    return (Get-HordeNightlySlotWait -MemoryShort $script:MemoryShort -Normal $SlotWaitSeconds -Short $ShortSlotWaitSeconds)
}

function Test-NightlyMayStart {
    # May a gated run of $Seconds start now and be over by the cutoff? The gate may wait for the slot first, for the
    # wait IN FORCE (Get-NightlySlotWait), not always the long one. With -RunCutoff (the suite phase): it may start
    # while its wait ends before -Cutoff, if its worst case ends by -RunCutoff (core Test-HordeNightlyMayStartSuiteRun).
    param([datetime]$Cutoff, [int]$Seconds, [Nullable[datetime]]$RunCutoff = $null)
    if ($null -ne $RunCutoff) { return (Test-HordeNightlyMayStartSuiteRun -Now (Get-Date) -SuiteCutoff $Cutoff -RunCutoff ([datetime]$RunCutoff) -WaitSeconds (Get-NightlySlotWait) -RunSeconds $Seconds) }
    return (Test-HordeNightlyMayStartRun -Now (Get-Date) -Cutoff $Cutoff -RunSeconds ($Seconds + (Get-NightlySlotWait)))
}

function Get-NightlyFloor {
    # The memory floor a gate of this repo kind gets now (core Get-HordeNightlyMemoryFloor): the night floor inside
    # 22:00 to 08:00, -MinFreeGB and -MinCommitHeadroomGB outside. -AtTime stands in for the clock (the suite).
    param([string]$Kind)
    $at = $(if ($AtTime -ne "") { $now } else { Get-Date })
    return (Get-HordeNightlyMemoryFloor -Now $at -Kind $Kind -DayFreeGB $MinFreeGB -DayCommitGB $MinCommitHeadroomGB)
}

function Get-NightlyFloorText {
    # "horde 1 GB free, pytest 2.5 GB free, 1 GB commit headroom" for the kinds of tonight's repos.
    param([string[]]$Kinds)
    $parts = @(); $commit = ""
    foreach ($k in @($Kinds | Select-Object -Unique)) { $f = Get-NightlyFloor $k; $parts += ($k + " " + $f.freeGB.ToString($Inv) + " GB free"); $commit = $f.commitGB.ToString($Inv) }
    return (($parts -join ", ") + ", " + $commit + " GB commit headroom")
}

function Get-NightlyChromeUserData {
    # Chrome's "User Data" folder, read only (-ChromeUserData for the suite).
    if ($ChromeUserData -ne "") { return $ChromeUserData }
    return (Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data")
}

function Invoke-NightlyAppCloser {
    # The app closer (tools/nightly/AppCloser.ps1), called before the guards and before every unit of the suite phase
    # until it has acted or given up for the night. Never in a suite run (-AtTime or -HeavySlotScript) and never with
    # -NoCloseApps. The night is the REAL clock's.
    param([datetime]$Cutoff)
    $s = $script:AppCloser
    if ($s.done) { return }
    if ($NoCloseApps -or $AtTime -ne "" -or $HeavySlotScript -ne "") {
        $s.done = $true
        $s.lines = @("APPS: nothing closed (" + $(if ($NoCloseApps) { "-NoCloseApps" } else { "a suite run: -AtTime or -HeavySlotScript" }) + ").")
        Write-NightlyNetLine $s.lines[0]
        return
    }
    $real = Get-Date
    $idle = $null
    try { $idle = Read-HordeIdleSeconds } catch { $idle = $null }
    $need = 600
    try { $ic = Get-HordeIdleConfig; if ($ic.ok) { $need = [int]$ic.idleSeconds } } catch { }
    $step = Get-HordeNightlyAppCloserStep -Now $real -Night (Test-HordeNightlyWindow -Now $real) -Idle $idle -NeedSeconds $need -NextTry $s.nextTry -Cutoff $Cutoff
    if ($step -ceq "wait") { return }
    if ($step -ceq "stop") {
        $s.done = $true
        $s.lines = @("APPS: nothing closed, the PC was not idle " + $need + " s before " + $Cutoff.ToString("HH:mm") + " (" + $s.tries + " tries).")
        Write-NightlyNetLine $s.lines[0]
        return
    }
    $s.tries++
    if ($step -ceq "busy") {
        $s.nextTry = $real.AddMinutes($AppRetryMinutes)
        $what = $(if ($null -ne $idle -and ("" + $idle.state) -ceq "known") { "idle " + $idle.seconds + " s of " + $need } else { "input clock unknown" })
        Write-NightlyNetLine ("app closer: the PC is in use (" + $what + "), nothing closed, next try " + $s.nextTry.ToString("HH:mm"))
        return
    }
    $s.done = $true
    $targets = @(Select-HordeNightlyAppProcesses -Processes @(Get-Process) -Names (Get-HordeNightlyCloseAppNames))
    $r = Close-HordeNightlyApps -Targets $targets -ForceNames (Get-HordeNightlyForceQuitAppNames) -WaitSeconds $AppCloseWaitSeconds
    foreach ($x in @($r.closed)) { Write-NightlyNetLine ("app closer: closed " + $x.name + " pid " + $x.pid + " " + $x.gb.ToString("0.000", $Inv) + " GB") }
    foreach ($x in @($r.forced)) { Write-NightlyNetLine ("app closer: FORCE-QUIT " + $x.name + " pid " + $x.pid + " " + $x.gb.ToString("0.000", $Inv) + " GB") }
    foreach ($x in @($r.running)) { Write-NightlyNetLine ("app closer: still running " + $x.name + " pid " + $x.pid + " " + $x.gb.ToString("0.000", $Inv) + " GB") }
    $s.lines = @(Format-HordeNightlyAppLines -Result $r) + @((Get-HordeNightlyChromeRestore -UserDataDir (Get-NightlyChromeUserData)).text)
    foreach ($l in $s.lines) { Write-NightlyNetLine $l }
}

function Get-NightlyProbes {
    # The night's probe answers, name -> { ok; why }, asked ONCE a night and logged. -ProbesFile is for the suite: a JSON
    # object of stand-in answers ({ "symlink": { "ok": false, "why": "..." } }), so a night is driven with no real probe.
    if ($null -ne $script:NightProbes) { return $script:NightProbes }
    $p = @{}
    if ($ProbesFile -ne "") {
        $o = ConvertFrom-HordeJson ([System.IO.File]::ReadAllText($ProbesFile))
        foreach ($q in $o.PSObject.Properties) { $p["" + $q.Name] = [pscustomobject]@{ ok = ($q.Value.ok -eq $true); why = ("" + $q.Value.why) } }
    } else { $p = Get-HordeNightlyProbes }
    foreach ($k in (@($p.Keys) | Sort-Object)) { Write-NightlyNetLine ("probe " + $k + ": " + $(if ($p[$k].ok -eq $true) { "yes" } else { "NO" }) + " - " + $p[$k].why) }
    $script:NightProbes = $p
    return $p
}

function Get-NightlySkipReason {
    # Why a horde unit is skipped tonight ("" when it runs): the needs its suite file declares at this tree (core
    # Read-HordeNightlyNeeds) against the night's probes. A suite that declares nothing is never probed for.
    param($Ctx, [string]$Unit)
    $rel = ($Unit -split '\|', 2)[0]
    $f = Join-Path $Ctx.tree ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return "" }
    $needs = @(Read-HordeNightlyNeeds -Lines @([System.IO.File]::ReadAllLines($f)))
    if ($needs.Count -eq 0) { return "" }
    return (Get-HordeNightlySkipReason -Needs $needs -Probes (Get-NightlyProbes))
}

function Invoke-NightlySlot {
    # One slot run through the gate: { code; timedOut; gate; out }. A hidden child; the gate's own closing line is the
    # truth about the run (heavy-slot: released exit=N). The child is ended by ITS PID and the tree under it on
    # timeout or STOP, never by name.
    param([string]$Script, [string]$Worktree, [string[]]$ScriptArgs = @(), [string]$Tag, [int]$Seconds = 0, [string]$Kind = "horde")
    if ($Seconds -le 0) { $Seconds = $RunSeconds }
    $floor = Get-NightlyFloor $Kind
    [void][System.IO.Directory]::CreateDirectory($RunDir)
    $safe = Get-HordeNightlyFileStem $Tag
    $out = Join-Path $RunDir ($safe + ".log")
    $gateOut = Join-Path $RunDir ($safe + ".gate")
    $wait = Get-NightlySlotWait
    $argv = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", ('"' + $HeavySlot + '"'), "-Script", ('"' + $Script + '"'), "-Worktree", ('"' + $Worktree + '"'),
        "-Out", ('"' + $out + '"'), "-MinFreeGB", $floor.freeGB.ToString($Inv), "-MinCommitHeadroomGB", $floor.commitGB.ToString($Inv), "-WaitSeconds", $wait, "-RunSeconds", $Seconds, "-NetRun")
    if (@($ScriptArgs).Count -gt 0) {
        $af = Join-Path $RunDir ($safe + ".args.json")
        Set-Content -LiteralPath $af -Value (ConvertTo-Json -InputObject @($ScriptArgs)) -Encoding Ascii
        $argv += @("-ArgsFile", ('"' + $af + '"'))
    }
    $p = Start-Process -FilePath $Ps51 -ArgumentList ($argv -join " ") -WorkingDirectory $WorkRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput $gateOut -RedirectStandardError ($gateOut + ".err")
    $null = $p.Handle
    try { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Idle } catch { }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $limit = $wait + $Seconds + 300
    $timedOut = $false
    while (-not $p.WaitForExit(15000)) {
        if ($clock.Elapsed.TotalSeconds -gt $limit -or (Test-Path -LiteralPath $StopFile)) {
            $timedOut = $true
            & taskkill.exe /PID $p.Id /T /F | Out-Null
            break
        }
    }
    $gate = Read-NightlyLog $gateOut
    $code = 124
    if (-not $timedOut) {
        $p.WaitForExit()
        $m = [regex]::Match($gate, 'heavy-slot: released exit=(\d+)')
        if ($m.Success) { $code = [int]$m.Groups[1].Value } else { $code = $p.ExitCode }
    }
    # Fail fast on memory, and keep who held it (core Update-HordeNightlyMemoryShort, Read-HordeNightlyMemoryHolders).
    $wasShort = $script:MemoryShort
    $script:MemoryShort = Update-HordeNightlyMemoryShort -Short $script:MemoryShort -Gate $gate
    if (Test-HordeNightlyMemoryGiveUp -Gate $gate) { $script:MemoryBack = [pscustomobject]@{ freeGB = 0.0; commitGB = 0.0 } }
    elseif (("" + $gate) -match '(?m)^heavy-slot: running ') { $script:MemoryBack = [pscustomobject]@{ freeGB = [math]::Max([double]$script:MemoryBack.freeGB, [double]$floor.freeGB); commitGB = [math]::Max([double]$script:MemoryBack.commitGB, [double]$floor.commitGB) } }
    if (Test-HordeNightlyMemoryGiveUp -Gate $gate) {
        $script:MemoryGiveUps++
        $h = @(Read-HordeNightlyMemoryHolders -Gate $gate)
        if ($h.Count -gt 0) { $script:MemoryHolders = $h }
    }
    if ($script:MemoryShort -and -not $wasShort) { Write-NightlyNetLine ($Tag + " gave up on memory: slot waits are " + (Get-NightlySlotWait) + " s until a gate gets its memory") }
    elseif ($wasShort -and -not $script:MemoryShort) { Write-NightlyNetLine ($Tag + " got its memory: slot waits are " + (Get-NightlySlotWait) + " s again") }
    $run = [pscustomobject]@{ code = $code; timedOut = $timedOut; gate = $gate; out = $out }
    # The suite phase reads the last run of a unit to tell a gate that ran nothing from a red (T-0491).
    $script:LastSlotRun = $run
    return $run
}

function Get-NightlyVerdict {
    # See Get-HordeNightlyVerdict (core): gate exit 124 is hung at the tip (-AtTip), unrun in a bisect, never red.
    param($Run, [switch]$AtTip)
    return (Get-HordeNightlyVerdict $Run -AtTip:$AtTip)
}

function Get-NightlyVenvArgs {
    # T-0564: the pytest-wrap arguments of a repo that runs in a venv of its own (its folder beside the tree); none for the others, which run in the shared python.
    param($Ctx)
    if (@($VenvRepos) -contains $Ctx.repo) { return @("-Venv", (Join-Path $Ctx.dir "venv")) }
    return @()
}

function Invoke-NightlyUnit {
    # Run one unit at the checked-out tree: unit ids are "<suite rel path>|ps51", "<suite rel path>|pwsh7",
    # "pytest-node|<node id>" and "flake8-critical". Returns the verdict word of Get-NightlyVerdict ("red" included);
    # -AtTip: this is the night's full run at the tip, not a bisect step.
    # -Seconds: the run limit (0: -RunSeconds), fitted to the end of the night by the suite phase.
    param($Ctx, [string]$Unit, [string]$Tag, [switch]$AtTip, [int]$Seconds = 0)
    $tree = $Ctx.tree
    if ($Ctx.kind -ceq "horde") {
        $rel, $sh = $Unit -split '\|', 2
        if ($sh -ceq "pwsh7") {
            $abs = Join-Path $tree ($rel -replace '/', '\')
            return (Get-NightlyVerdict (Invoke-NightlySlot -Script "pwsh-wrap.ps1" -Worktree $WrapDir -ScriptArgs @($abs, $tree) -Tag $Tag -Seconds $Seconds) -AtTip:$AtTip)
        }
        return (Get-NightlyVerdict (Invoke-NightlySlot -Script ($rel -replace '/', '\') -Worktree $tree -Tag $Tag -Seconds $Seconds) -AtTip:$AtTip)
    }
    if ($Unit -ceq "flake8-critical") {
        return (Get-NightlyVerdict (Invoke-NightlySlot -Kind "pytest" -Script "pytest-wrap.ps1" -Worktree $WrapDir -ScriptArgs (@("-Tree", $tree, "-Mode", "flake8") + @(Get-NightlyVenvArgs $Ctx)) -Tag $Tag -Seconds $Seconds) -AtTip:$AtTip)
    }
    $node = ($Unit -split '\|', 2)[1]
    $nf = Join-Path $RunDir ((Get-HordeNightlyFileStem $Tag) + ".nodes")
    [System.IO.File]::WriteAllText($nf, $node + "`n")
    $r = Invoke-NightlySlot -Kind "pytest" -Script "pytest-wrap.ps1" -Worktree $WrapDir -ScriptArgs (@("-Tree", $tree, "-Mode", "nodes", "-NodesFile", $nf) + @(Get-NightlyVenvArgs $Ctx)) -Tag $Tag -Seconds $Seconds
    # pytest 4 (usage error: the file is not there) and 5 (nothing collected): the test is not in this commit.
    if (-not $r.timedOut -and ($r.code -eq 4 -or $r.code -eq 5)) { return "absent" }
    return (Get-NightlyVerdict $r -AtTip:$AtTip)
}

function Read-NightlyState {
    # core Read-HordeNightlyStateFile: the same reader the accept tool uses (tools/nightly/Accept-NightlyRed.ps1).
    param([string]$Path)
    return (Read-HordeNightlyStateFile -Path $Path -Say { param($l) Write-NightlyNetLine $l })
}

function Write-NightlyState {
    # core Write-HordeNightlyStateFile: a temp file beside the state, then a move over it.
    param([string]$Path, $State)
    Write-HordeNightlyStateFile -Path $Path -State $State
}

function New-NightlyContext {
    # Phase 0 of one repo: its clone at origin/<branch>, its state, its merges. Nothing is run.
    param([string]$Spec)
    $parts = $Spec -split ":"
    if ($parts.Count -ne 3 -or $parts[0] -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -or @("horde", "pytest") -cnotcontains $parts[1]) { throw ("a -Repos entry must be OWNER/REPO:horde|pytest:BRANCH, not '" + $Spec + "'") }
    $repo = $parts[0]; $kind = $parts[1]; $branch = $parts[2]
    $dir = Join-Path $WorkRoot ($repo -replace '/', '__')
    $tree = Join-Path $dir "tree"
    [void][System.IO.Directory]::CreateDirectory($dir)
    if (-not (Test-Path -LiteralPath (Join-Path $tree ".git"))) { Invoke-NightlyNetGit -GitArgs @("-c", "core.longpaths=true", "clone", "-q", ("https://github.com/" + $repo + ".git"), $tree) -What ("git clone of " + $repo) }
    [void](Invoke-NightlyGit $tree @("config", "core.longpaths", "true"))
    Invoke-NightlyNetGit -GitArgs @("-C", $tree, "fetch", "--quiet", "origin") -What ("git fetch of " + $repo)
    [void](Invoke-NightlyGit $tree @("checkout", "--quiet", "--detach", ("origin/" + $branch)))
    [void](Invoke-NightlyGit $tree @("reset", "--hard", "--quiet", ("origin/" + $branch)))
    [void](Invoke-NightlyGit $tree @("clean", "-fdq"))
    $tip = ("" + @(Invoke-NightlyGit $tree @("rev-parse", "HEAD"))[0]).Trim()
    $statePath = Join-Path $dir "state.json"
    $state = Read-NightlyState $statePath
    $notes = @()
    $gitLines = @()
    if ($state.lastTip -ne "") {
        # --quiet prints nothing when the commit is not there; a 2> redirect would raise under 5.1 and Stop.
        $ok = $false
        $known = @(Invoke-NightlyGit $tree @("rev-parse", "--verify", "--quiet", ($state.lastTip + "^{commit}")) -AllowFail)
        if ($known.Count -gt 0 -and $known[0] -match '^[0-9a-f]{40}$') { $ok = $true }
        $global:LASTEXITCODE = 0
        if ($ok) { $gitLines = @(Invoke-NightlyGit $tree @("log", "--first-parent", "--reverse", "--format=%H%x09%s", ($state.lastTip + ".." + $tip))) }
        else { $notes += ("last night's tip " + $state.lastTip.Substring(0, 8) + " is not in the clone (history rewritten?), so no merge range could be listed") ; $state.lastTip = "" }
    } else { $notes += "first run for this repo: no baseline from last night, so no merge is named" }
    $owedPath = Join-Path (Join-Path (Get-HordeHome) "merge") "guards-owed.jsonl"
    $owed = $null
    if (Test-Path -LiteralPath $owedPath) {
        $owed = Read-HordeNightlyOwed -Lines @([System.IO.File]::ReadAllLines($owedPath)) -Repo $repo
        if ($owed.bad -gt 0) { $notes += ("" + $owed.bad + " lines of guards-owed.jsonl were not JSON and were skipped") }
    }
    $merges = @(Get-HordeNightlyMerges -GitLines $gitLines -Owed $owed)
    return [pscustomobject]@{ repo = $repo; kind = $kind; branch = $branch; dir = $dir; tree = $tree; tip = $tip; statePath = $statePath; state = $state
        merges = $merges; notes = @($notes); units = @(); verdicts = @{}; skipReasons = @{}; guards = [pscustomobject]@{ state = "not run"; text = "" }; unrun = 0; compare = $null; culprits = @(); incomplete = ""
        later = [System.Collections.Generic.List[string]]::new(); requeued = @{}; pytestDecided = $false; memoryLater = @{}; notRunTold = @{}; carried = @{} }
}

function Write-NightlyFinished {
    # T-0600: the finished record of one unit at the tip, written AFTER its verdict was decided from the gate's own exit, so a
    # unit the PC died in never has one. A carried unit is not written again: its record stays in the folder that ran it, so a
    # second retry finds it there. Never throws: a record that cannot be written costs a rerun, not the night.
    # A record needs a log with something in it: an empty log proves nothing ran (the reader asks the same).
    param($Ctx, [string]$Unit, [string]$Verdict, [string]$Log, [string[]]$Nodes = @())
    try {
        $lf = Join-Path $RunDir $Log
        if (-not (Test-Path -LiteralPath $lf -PathType Leaf) -or (Get-Item -LiteralPath $lf).Length -le 0) { return }
        [void][System.IO.Directory]::CreateDirectory($RunDir)
        $rec = [ordered]@{ night = $Date; repo = $Ctx.repo; tip = $Ctx.tip; unit = $Unit; verdict = $Verdict; log = $Log; nodes = @($Nodes); at = (Get-Date).ToString("s") }
        [System.IO.File]::AppendAllText((Join-Path $RunDir "finished.jsonl"), ((ConvertTo-Json -InputObject $rec -Compress) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-NightlyNetLine ("the finished record of " + $Unit + " could not be written: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))) }
}

function Test-NightlyRecordable {
    # T-0600: did this verdict come from the suite really running? green: the gate's exit 0. red: only a real test-failure exit.
    # A pytest repo's wrapper says 1 for failing tests and 70 (or 71) for its own failures (no python, no verdict line): those
    # read red in Get-HordeNightlyVerdict but are no result of the tests, so they are never recorded. A horde unit's red is the
    # suite's own exit, whatever it is, except the wrapper's 70. No exit code at all is never recorded.
    param($Ctx, [string]$Verdict, $Run)
    if ($null -eq $Run -or $null -eq $Run.code -or "" + $Run.code -eq "") { return $false }
    $c = [int]$Run.code
    if ($Verdict -ceq "green") { return ($c -eq 0) }
    if ($Verdict -cne "red") { return $false }
    if ($Ctx.kind -ceq "pytest") { return ($c -eq 1) }
    return ($c -ne 70)
}

function Read-NightlyFinished {
    # T-0600: the units of THIS night, repo and tip that an earlier run folder holds a finished record for: unit -> { verdict; nodes;
    # from (the run folder) }. Oldest folder first, so the newest record of a unit wins. A record counts only when it is green or red, its log file
    # is still beside it with something in it, and it names tonight's label, this repo and this exact tip. Unreadable lines are skipped. stale: how
    # many records of this night and repo were left out because the tip had moved.
    param($Ctx)
    $found = @{}
    $stale = 0
    $runs = Join-Path $WorkRoot "runs"
    if (-not (Test-Path -LiteralPath $runs)) { return [pscustomobject]@{ units = $found; stale = 0 } }
    foreach ($d in @(Get-ChildItem -LiteralPath $runs -Directory | Sort-Object Name)) {
        if ($d.FullName -ceq $RunDir) { continue }
        $f = Join-Path $d.FullName "finished.jsonl"
        if (-not (Test-Path -LiteralPath $f)) { continue }
        # A file that is locked or cannot be read costs its own units a rerun, never the night.
        $lines = $null
        try { $lines = @([System.IO.File]::ReadAllLines($f, (New-Object System.Text.UTF8Encoding($false)))) }
        catch { Write-NightlyNetLine ("the finished records of run " + $d.Name + " could not be read, its units run again: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))); continue }
        foreach ($line in $lines) {
            if ($line.Trim() -eq "") { continue }
            try {
                $r = ConvertFrom-HordeJson $line
                if (("" + $r.night) -cne $Date -or ("" + $r.repo) -cne $Ctx.repo) { continue }
                if (("" + $r.tip) -cne $Ctx.tip) { $stale++; continue }
                $v = "" + $r.verdict
                if ($v -cne "green" -and $v -cne "red") { continue }
                $log = "" + $r.log
                if ($log -eq "" -or $log -ne [System.IO.Path]::GetFileName($log) -or -not (Test-Path -LiteralPath (Join-Path $d.FullName $log) -PathType Leaf) -or (Get-Item -LiteralPath (Join-Path $d.FullName $log)).Length -le 0) { continue }
                $found["" + $r.unit] = [pscustomobject]@{ verdict = $v; nodes = @(@($r.nodes) | Where-Object { "" + $_ -ne "" } | ForEach-Object { "" + $_ }); from = $d.Name }
            } catch { }
        }
    }
    return [pscustomobject]@{ units = $found; stale = $stale }
}

function Get-NightlyUnits {
    # The units of the full suite at the tip. horde: every suite of the tree's SuiteFiles, minus the machine-bound ones,
    # in both shells. pytest: the one whole run (its failing nodes become the units) and flake8.
    param($Ctx)
    if ($Ctx.kind -ceq "pytest") { return @("pytest-all", "flake8-critical") }
    . (Join-Path $Ctx.tree "test\lib\SuiteFiles.ps1")
    $full = (Get-Item -LiteralPath $Ctx.tree).FullName.TrimEnd('\')
    $bound = @{}
    foreach ($m in @(Get-HordeMachineBoundSuites)) { $bound[$m.path] = $true }
    $all = @()
    foreach ($f in @(Get-HordeSuiteFiles -Root $full)) { $rel = $f.FullName.Substring($full.Length + 1).Replace('\', '/'); if (-not $bound.ContainsKey($rel)) { $all += $rel } }
    if (@($Only).Count -gt 0) { $all = @($all | Where-Object { $r = $_; @($Only | Where-Object { $r -like ("*" + $_ + "*") }).Count -gt 0 }) }
    if ($Limit -gt 0 -and $all.Count -gt $Limit) { $all = @($all[0..($Limit - 1)]) }
    $units = @()
    foreach ($r in $all) { foreach ($s in $Shells) { $units += ($r + "|" + $s) } }
    return $units
}

function Invoke-NightlyPhaseOne {
    # The guards and the full suite of one repo, until -Cutoff. Fills verdicts, guards, unrun, incomplete.
    # -RunCutoff: the time every run must be over by (the suite phase may run into the bisect reserve, never past it).
    # -Retries: the second pass, run once every repo's first pass is over (T-0504): only the units this repo's first
    # pass sent back ($Ctx.later), no guards, and none is sent back again.
    param($Ctx, [datetime]$Cutoff, [datetime]$RunCutoff, [switch]$Retries)
    $tag = ($Ctx.repo -replace '/', '_')
    if ($Retries) { if ($Ctx.later.Count -gt 0) { Invoke-NightlyUnitQueue -Ctx $Ctx -Queue @($Ctx.later) -Tag $tag -Cutoff $Cutoff -RunCutoff $RunCutoff -Retries }; return }
    Invoke-NightlyAppCloser -Cutoff $Cutoff
    # THE GUARDS (horde): `horde merge -RunOwed -Json` through the gate (tools/nightly/guards-wrap.ps1 reads its -Json last line, F's shape of PR 375):
    if ($Ctx.kind -ceq "horde") {
        if (-not (Test-NightlyMayStart -Cutoff $Cutoff -Seconds $LongRunSeconds -RunCutoff $RunCutoff)) { $Ctx.guards = [pscustomobject]@{ state = "not run"; text = "the night ran out before the guards could start" } }
        else {
            $g = Invoke-NightlySlot -Script "guards-wrap.ps1" -Worktree $WrapDir -ScriptArgs @("-Horde", $HordeScript, "-Repo", $Ctx.repo) -Tag ($tag + "-guards") -Seconds $LongRunSeconds
            $text = Get-HordeNightlyGuardsNoticeText -Output (Read-NightlyLog $g.out)
            # core Get-HordeNightlyGuardsOutputState: green or NOTHING OWED (the wrapper's own last line), RED, not run, could not run, and the sha it ran on.
            $gAns = Get-HordeNightlyGuardsOutputState -Code $g.code -TimedOut:$g.timedOut -Output (Read-NightlyLog $g.out)
            $st = $gAns.state
            if ($st -like "not run*") { $text = "" }
            $Ctx.guards = [pscustomobject]@{ state = $st; text = $text }
        }
    } else { $Ctx.guards = [pscustomobject]@{ state = "no repo-wide guard list (flake8 critical is a unit below)"; text = "" } }
    $units = Get-NightlyUnits $Ctx
    $Ctx.units = @($units)
    # T-0600: units an earlier run of this night finished are taken as done (see the header), and the report says so.
    $fin = [pscustomobject]@{ units = @{}; stale = 0 }
    try { $fin = Read-NightlyFinished $Ctx } catch { Write-NightlyNetLine ("the finished records could not be read, every unit runs: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))) }
    foreach ($u in $units) { if ($fin.units.ContainsKey($u)) { $Ctx.carried[$u] = $fin.units[$u] } }
    if ($Ctx.carried.Count -gt 0) {
        $origins = @($Ctx.carried.Values | ForEach-Object { $_.from } | Sort-Object -Unique)
        $msg = "RESUMED: " + $Ctx.carried.Count + " units finished in an earlier run of this night and were carried over from " + $(if ($origins.Count -eq 1) { "run " } else { "runs " }) + ($origins -join ", ") + " and not run again, with their real verdicts"
        $Ctx.notes += $msg
        Write-NightlyNetLine ($Ctx.repo + " " + $msg)
    }
    if ($fin.stale -gt 0) { $m = $Ctx.repo + ": " + $fin.stale + " finished records of an earlier run of this night were not carried: the repo tip has moved since"; $Ctx.notes += $m; Write-NightlyNetLine $m }
    Invoke-NightlyUnitQueue -Ctx $Ctx -Queue @($units) -Tag $tag -Cutoff $Cutoff -RunCutoff $RunCutoff
}

function Invoke-NightlyMemoryRetries {
    # T-0514 (a): once a gate has RUN at a floor at least a unit's own (its memory was had), every unit any repo sent back
    # ON MEMORY at that floor or lower is tried again now, as a second try (never sent back again). A unit sent back because
    # the SLOT was held keeps its T-0504 place after every repo's first pass: the slot holder may well still hold it.
    param([datetime]$Cutoff, [datetime]$RunCutoff)
    $back = $script:MemoryBack
    if ([double]$back.freeGB -le 0) { return }
    foreach ($c in @($script:NightCtxs)) {
        $q = @($c.later | Where-Object { $c.memoryLater.ContainsKey($_) -and [double]$c.memoryLater[$_].freeGB -le [double]$back.freeGB -and [double]$c.memoryLater[$_].commitGB -le [double]$back.commitGB })
        if ($q.Count -eq 0) { continue }
        foreach ($u in $q) { [void]$c.later.Remove($u); Write-NightlyNetLine ($c.repo + " " + $u + ": a gate got its memory, so it is tried again now") }
        Invoke-NightlyUnitQueue -Ctx $c -Queue $q -Tag ($c.repo -replace '/', '_') -Cutoff $Cutoff -RunCutoff $RunCutoff -Retries
    }
}

function Invoke-NightlyUnitQueue {
    # The units of one repo, in order. A unit whose gate ran nothing (core Test-HordeNightlySlotLost: 125 or 128) is
    # tried again ONCE (T-0491), so a slot held by another lane early in the night costs a later try, not the unit.
    # The second try waits for EVERY repo's first pass (T-0504): $Ctx.later, run by Invoke-NightlyPhaseOne -Retries.
    # Nights 2026-11-20 and 11-21: Universal pytest-all gave up on memory at 22:16; tried again at the end of its own
    # 2-unit queue it came back 4 minutes later, with the memory still held, and gave up again; 480 horde units then ran.
    param($Ctx, [string[]]$Queue, [string]$Tag, [datetime]$Cutoff, [datetime]$RunCutoff, [switch]$Retries)
    foreach ($u in @($Queue)) {
        if (-not $Retries) { Invoke-NightlyMemoryRetries -Cutoff $Cutoff -RunCutoff $RunCutoff }
        if (Test-Path -LiteralPath $StopFile) { $Ctx.incomplete = "STOP file seen"; break }
        # T-0600: a unit an earlier run of this night finished is done: its real verdict, no gate, no time spent.
        if ($Ctx.carried.ContainsKey($u)) {
            $c = $Ctx.carried[$u]
            if ($u -ceq "pytest-all") { foreach ($n in @($c.nodes)) { $Ctx.verdicts["pytest-node|" + $n] = "red" }; $Ctx.pytestDecided = $true }
            $Ctx.verdicts[$u] = $c.verdict
            Write-NightlyNetLine ($Ctx.repo + " " + $u + " -> " + $c.verdict + ", carried over from run " + $c.from)
            continue
        }
        # A unit whose declared need the night lacks is SKIPPED with the reason: not run, not red, never green.
        if ($Ctx.kind -ceq "horde") {
            $skip = Get-NightlySkipReason -Ctx $Ctx -Unit $u
            if ($skip -ne "") { $Ctx.verdicts[$u] = "skipped"; $Ctx.skipReasons[$u] = $skip; Write-NightlyNetLine ($Ctx.repo + " " + $u + " -> skipped, " + $skip); continue }
        }
        $need = $(if ($u -ceq "pytest-all") { $LongRunSeconds } else { $RunSeconds })
        Invoke-NightlyAppCloser -Cutoff $Cutoff
        # The run limit fitted to the night (core Get-HordeNightlySuiteRunSeconds); the whole pytest run is never cut short.
        $secs = Get-HordeNightlySuiteRunSeconds -Now (Get-Date) -SuiteCutoff $Cutoff -RunCutoff $RunCutoff -WaitSeconds (Get-NightlySlotWait) -RunSeconds $need -MinSeconds $(if ($u -ceq "pytest-all") { $need } else { $MinFitSeconds })
        # A unit that no longer fits is SKIPPED, never a break: a shorter unit behind it may still fit (T-0514; night
        # 2026-11-22 the 3600 s pytest-all no longer fitted and the break dropped flake8-critical behind it, which did).
        # It gets no verdict, so Complete-NightlyUnrun counts it not run.
        if ($secs -le 0) { $Ctx.incomplete = "the night ran out before every unit ran"; $Ctx.notRunTold[$u] = $true; Write-NightlyNetLine ($Ctx.repo + " " + $u + " -> not tried, the night has no room for it (needs " + $need + " s, " + [int][math]::Floor(($RunCutoff - (Get-Date)).TotalSeconds) + " s to the run cutoff, slot wait " + (Get-NightlySlotWait) + " s)"); continue }
        if ($u -ceq "pytest-all") {
            $nf = Join-Path $RunDir ($tag + "-nodes.txt")
            if (Test-Path -LiteralPath $nf) { Remove-Item -LiteralPath $nf -Force }
            # T-0538: pytest-all logs its own verdict line like every other unit (T-0519: nightly.log said nothing when it
            # finished, so a reader could not see that it passed or how long it took). Gate wait included, like the others.
            $pclock = [System.Diagnostics.Stopwatch]::StartNew()
            $r = Invoke-NightlySlot -Kind "pytest" -Script "pytest-wrap.ps1" -Worktree $WrapDir -ScriptArgs (@("-Tree", $Ctx.tree, "-Mode", "all", "-NodesFile", $nf) + @(Get-NightlyVenvArgs $Ctx)) -Tag ($tag + "-pytest-all") -Seconds $LongRunSeconds
            if ((Test-HordeNightlySlotLost $r) -and -not $Retries -and -not $Ctx.requeued.ContainsKey($u)) { $Ctx.requeued[$u] = $true; $Ctx.later.Add($u); if (Test-HordeNightlyMemoryGiveUp -Gate $r.gate) { $Ctx.memoryLater[$u] = (Get-NightlyFloor $Ctx.kind) }; Write-NightlyNetLine ($Ctx.repo + " " + $u + " gave up waiting for the slot (exit " + $r.code + "): back on the end of the night's queue"); continue }
            $Ctx.pytestDecided = $true
            $nodes = @()
            if (Test-Path -LiteralPath $nf) { $nodes = @(Get-Content -LiteralPath $nf | Where-Object { $_.Trim() -ne "" } | ForEach-Object { $_.Trim() }) }
            # Only a run that finished as pytest does (exit 0, or 1 with the failing nodes it named) is a verdict. A timeout,
            # a crash, a missing python or a failed collection (the wrap says 70 and 71) is UNRUN, never green.
            $finished = (-not $r.timedOut) -and (Test-Path -LiteralPath $nf) -and (($r.code -eq 0) -or ($r.code -eq 1 -and $nodes.Count -gt 0))
            if (-not $finished) { $evNote = $(if (Test-Path -LiteralPath ($nf + ".nonverdict.txt")) { "; the pytest evidence is in " + $nf + ".nonverdict.txt" } else { "" }); Write-NightlyNetLine ($Ctx.repo + " pytest-all did not finish as pytest does (exit " + $r.code + ", timed out " + $r.timedOut + ")" + $evNote); $Ctx.incomplete = "the pytest run did not complete"; $Ctx.unrun++; continue }
            foreach ($n in $nodes) { $Ctx.verdicts["pytest-node|" + $n] = "red" }
            # The run-level verdict stays green; red nodes are counted by their own verdicts. Only the log says how many.
            Write-NightlyNetLine ($Ctx.repo + " pytest-all -> " + $(if ($nodes.Count -eq 0) { "green" } else { "finished" }) + " in " + [int]$pclock.Elapsed.TotalSeconds + " s" + $(if ($nodes.Count -gt 0) { ", " + $nodes.Count + " nodes red" } else { "" }))
            $Ctx.verdicts["pytest-all"] = "green"
            Write-NightlyFinished -Ctx $Ctx -Unit $u -Verdict "green" -Log ([System.IO.Path]::GetFileName($r.out)) -Nodes $nodes
            continue
        }
        # Each unit's time, gate wait included, is logged: the measured night is tomorrow's time budget.
        $uclock = [System.Diagnostics.Stopwatch]::StartNew()
        $script:LastSlotRun = $null
        $v = Invoke-NightlyUnit -Ctx $Ctx -Unit $u -Tag ($tag + "-" + $u) -AtTip -Seconds $secs
        if ($v -ceq "unrun" -and (Test-HordeNightlySlotLost $script:LastSlotRun) -and -not $Retries -and -not $Ctx.requeued.ContainsKey($u)) { $Ctx.requeued[$u] = $true; $Ctx.later.Add($u); if (Test-HordeNightlyMemoryGiveUp -Gate $script:LastSlotRun.gate) { $Ctx.memoryLater[$u] = (Get-NightlyFloor $Ctx.kind) }; Write-NightlyNetLine ($Ctx.repo + " " + $u + " gave up waiting for the slot (exit " + $script:LastSlotRun.code + "): back on the end of the night's queue"); continue }
        # Past a limit cut short by the end of the night is not a hang: it is unrun, and runs again tomorrow.
        if ($v -ceq "hung" -and $secs -lt $need) { $v = "unrun" }
        Write-NightlyNetLine ($Ctx.repo + " " + $u + " -> " + $v + " in " + [int]$uclock.Elapsed.TotalSeconds + " s")
        if ($v -ceq "absent") { continue }
        $Ctx.verdicts[$u] = $v
        if (Test-NightlyRecordable -Ctx $Ctx -Verdict $v -Run $script:LastSlotRun) { Write-NightlyFinished -Ctx $Ctx -Unit $u -Verdict $v -Log ([System.IO.Path]::GetFileName($script:LastSlotRun.out)) }
        if ($v -ceq "unrun") { $Ctx.unrun++ }
    }
    # The memory may have come back on this repo's last unit: try those now, before the next repo's guards.
    if (-not $Retries) { Invoke-NightlyMemoryRetries -RunCutoff $RunCutoff -Cutoff $Cutoff }
}

function Complete-NightlyUnrun {
    # After both passes: every unit with no verdict is NOT RUN, never dropped from the count.
    param($Ctx)
    $Ctx.unrun += @($Ctx.units | Where-Object { -not $Ctx.verdicts.ContainsKey($_) -and $_ -cne "pytest-all" }).Count
    # pytest-all never decided (sent back with no second try, not tried because it no longer fitted, or a STOP): unrun.
    if (@($Ctx.units) -ccontains "pytest-all" -and -not $Ctx.pytestDecided) { $Ctx.unrun++; if ($Ctx.incomplete -eq "") { $Ctx.incomplete = "the pytest run did not complete" } }
    # T-0514 (c): each of them gets ONE line saying why (nights 11-20 to 11-22 the log never said which units were not
    # tried). A unit already logged as not tried (no room) is not logged again.
    foreach ($u in @($Ctx.units)) {
        if ($Ctx.verdicts.ContainsKey($u) -or $Ctx.notRunTold.ContainsKey($u)) { continue }
        if ($u -ceq "pytest-all" -and $Ctx.pytestDecided) { continue }
        $why = $(if ($Ctx.incomplete -ne "") { $Ctx.incomplete } else { "it was never reached" })
        if ($Ctx.requeued.ContainsKey($u)) { $why = "it gave up waiting for the slot and its second try never came: " + $why }
        $Ctx.notRunTold[$u] = $true
        Write-NightlyNetLine ($Ctx.repo + " " + $u + " -> not run, " + $why)
    }
}

function Complete-NightlyCompare {
    # Verdicts against last night's, with the pytest rule: a node red now and not in last night's red list was GREEN then.
    param($Ctx)
    $last = @{}
    foreach ($k in @($Ctx.state.units.Keys)) { $last[$k] = $Ctx.state.units[$k] }
    if ($Ctx.kind -ceq "pytest" -and $Ctx.state.lastTip -ne "") {
        foreach ($k in @($Ctx.verdicts.Keys)) { if ($k -like "pytest-node|*" -and $Ctx.verdicts[$k] -ceq "red" -and -not $last.ContainsKey($k)) { $last[$k] = "green" } }
    }
    $now = @{}
    foreach ($k in @($Ctx.verdicts.Keys)) { if ($k -cne "pytest-all") { $now[$k] = $Ctx.verdicts[$k] } }
    $Ctx.compare = Compare-HordeNightlyVerdicts -Now $now -Last $last
}

function Invoke-NightlyBisect {
    param($Ctx, [datetime]$Cutoff)
    $script:BisectLeft = $MaxBisectRuns
    $shas = @($Ctx.merges | ForEach-Object { $_.sha })
    $memo = @{}
    $todo = @($Ctx.compare.newlyRed)
    $left = $todo.Count
    foreach ($u in $todo) {
        # The reserve is shared by the whole repo: each unit gets its fair share of what is left (at least 2 runs).
        $budget = [Math]::Max(2, [int][Math]::Ceiling($script:BisectLeft / [Math]::Max(1, $left)))
        $left--
        # T-0514 (c): the runs that HAPPENED. Find-HordeNightlyCulprit counts a step before it asks, so a step whose gate ran
        # nothing, or that the clock or a STOP kept from starting, was reported as a run: night 11-25, 12 bisects each
        # "inconclusive in 1 runs" with 0 run (7 gates gave up on memory, 5 stopped by the clock with no line at all).
        $script:BisectRan = 0
        $isRed = {
            param($sha)
            $key = $sha + "|" + $u
            if ($memo.ContainsKey($key)) { return $memo[$key] }
            $at = $Ctx.repo + " bisect " + $u + " at " + $sha.Substring(0, 8) + " not run: "
            if (Test-Path -LiteralPath $StopFile) { Write-NightlyNetLine ($at + "STOP file seen"); return $null }
            if (-not (Test-NightlyMayStart -Cutoff $Cutoff -Seconds $RunSeconds)) { Write-NightlyNetLine ($at + "the night has no room for it (needs " + $RunSeconds + " s, " + [int][math]::Floor(($Cutoff - (Get-Date)).TotalSeconds) + " s to the cutoff, slot wait " + (Get-NightlySlotWait) + " s)"); return $null }
            try {
                [void](Invoke-NightlyGit $Ctx.tree @("checkout", "--quiet", "--detach", $sha))
                [void](Invoke-NightlyGit $Ctx.tree @("clean", "-fdq"))
            } catch { Write-NightlyNetLine ("bisect checkout of " + $sha + " failed: " + $_.Exception.Message); return $null }
            $script:LastSlotRun = $null
            $v = Invoke-NightlyUnit -Ctx $Ctx -Unit $u -Tag (($Ctx.repo -replace '/', '_') + "-bisect-" + $sha.Substring(0, 8) + "-" + $u)
            if (Test-HordeNightlySlotLost $script:LastSlotRun) {
                Write-NightlyNetLine ($at + $(if (Test-HordeNightlyMemoryGiveUp -Gate $script:LastSlotRun.gate) { "the gate gave up waiting for memory" } else { "the gate ran nothing" }) + " (exit " + $script:LastSlotRun.code + ")")
            } elseif ($null -ne $script:LastSlotRun) { $script:BisectRan++ }
            $res = ConvertTo-HordeNightlyBisectAnswer $v
            $memo[$key] = $res
            return $res
        }
        $found = Find-HordeNightlyCulprit -Merges $shas -IsRed $isRed -MaxRuns $budget -Base $Ctx.state.lastTip
        $merge = $null
        if ($found.state -ceq "found") { $merge = @($Ctx.merges | Where-Object { $_.sha -ceq $found.sha })[0] }
        $ran = [int]$script:BisectRan
        $Ctx.culprits += [pscustomobject]@{ unit = $u; state = $found.state; sha = $found.sha; merge = $merge; runs = $ran; between = $found.between }
        $script:BisectLeft = [Math]::Max(0, $script:BisectLeft - $ran)
        Write-NightlyNetLine ($Ctx.repo + " bisect " + $u + " -> " + $found.state + " " + $found.sha + " in " + $ran + " runs")
    }
    [void](Invoke-NightlyGit $Ctx.tree @("checkout", "--quiet", "--detach", $Ctx.tip))
}

function Save-NightlyState {
    # core Update-HordeNightlyState decides: tonight's verdicts always, the tip only when every unit ran, and what M was
    # not told (the tell failed) kept pending for the next report.
    param($Ctx, $Row, [bool]$Told)
    # The seed marker first (core Write-HordeNightlySeedMarker: once, beside the state), so a state that fails to save after it never seeds again.
    if ($true -eq $Row.baselineSet) { Write-HordeNightlySeedMarker -StatePath $Ctx.statePath -Date $Date }
    $next = Update-HordeNightlyState -State $Ctx.state -Verdicts $Ctx.verdicts -Kind $Ctx.kind -Tip $Ctx.tip -Complete ($Ctx.incomplete -eq "" -and $Ctx.unrun -eq 0) -Told $Told -Findings @(Get-HordeNightlyFindingLines -Row $Row) -Date $Date -AcceptedReds $Row.acceptedReds
    Write-NightlyState -Path $Ctx.statePath -State $next
}

# ---------------------------------------------------------------- the run
# THE WORK FOLDER FIRST, before the first log line (review of PR 380, finding 6: the log writer ran before it existed, so a fresh
# box lost the window line). If it cannot be made (a bad -WorkRoot, an ACL, a full disk) the log and the report go to a
# folder under the temp path instead, and the run fails below through the catch, which tells M from there.
$setupError = ""
try { [void][System.IO.Directory]::CreateDirectory($WorkRoot); [void][System.IO.Directory]::CreateDirectory($ReportDir) }
catch {
    $setupError = "the work folder " + $WorkRoot + " could not be made: " + $_.Exception.Message
    $fallback = Join-Path ([System.IO.Path]::GetTempPath()) "horde-nightly-fallback"
    try { [void][System.IO.Directory]::CreateDirectory($fallback) } catch { }
    $LogFile = Join-Path $fallback "nightly.log"
    $ReportDir = $fallback
}
# Runs end -ReportReserveMinutes (15) before 07:30, so the report, the tell and the save are done by then.
$cutoff = Get-HordeNightlyRunCutoff -Now $now -ReportReserveMinutes $ReportReserveMinutes
$inWindow = Test-HordeNightlyWindow -Now $now
Write-NightlyNetLine ("nightly net " + $Date + ": window " + $(if ($inWindow) { "open" } else { "CLOSED" }) + ", cutoff " + $cutoff.ToString("s") + ", repos " + ($Repos -join ", "))

function Send-NightlyReport {
    # Tell M (core Invoke-HordeNightlyTell): 0 told, 3 not told, the report stays in the report folder.
    # -ReportPath is the full report file, named in the log when the tell fails; -File is what is sent (the mail copy, T-0577).
    param([string]$File, [string]$ReportPath = "")
    return (Invoke-HordeNightlyTell -Program $TellProgram -Target $Target -File $File -ReportPath $ReportPath -NoTell:$NoTell -RetrySeconds $TellRetrySeconds -TimeoutSeconds 300 -Say { param($l) Write-NightlyNetLine $l })
}

function Write-NightlyMailCopy {
    # T-0577: writes the mail copy beside the full report and returns the file to tell. The report file is already written whole; a mail
    # copy that cannot be written is logged and the FULL report is told instead, so a finished night never turns FAILED because of it.
    param([string]$Body, [string]$File, [string]$MailFile)
    try {
        [System.IO.File]::WriteAllText($MailFile, (New-HordeNightlyMailBody -Report $Body -Limit $MailLimit -FullPath $File) + "`n")
        return $MailFile
    } catch {
        Write-NightlyNetLine ("the mail copy could not be written, the full report is told instead: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message)))
        return $File
    }
}

if (-not $inWindow -and -not $Plan) {
    # Never a silent refusal (T-0397): three nights in a row (2026-11-01 to 11-03) started an hour early, ran nothing
    # and told nobody. M hears it, and the exit stays 4 whether or not the tell gets through.
    Write-NightlyNetLine "outside the night window (22:00 to 07:30): nothing run"
    try {
        $refused = Join-Path $ReportDir ($Date + "-REFUSED.txt")
        [System.IO.File]::WriteAllText($refused, (ConvertTo-HordeNightlyText ("NIGHTLY NET " + $Date + ": NOT RUN, started at " + $now.ToString("yyyy-MM-dd HH:mm", $Inv) + ", outside the night window (22:00 to 07:30), so nothing ran. Check the schedule's start time. Log: " + $LogFile)) + "`n")
        [void](Send-NightlyReport $refused)
    } catch { Write-NightlyNetLine ("the refused-start report failed: " + $_.Exception.Message) }
    exit 4
}

$mutex = $null
$held = $false
try {
    # Inside the try (T-0331 N7): a failure here is a FAILED night told to M, not a silent one.
    if ($setupError -ne "") { throw $setupError }
    $mutex = New-Object System.Threading.Mutex($false, $MutexName)
    if (-not $Plan) {
    # A killed run can leave the mutex abandoned: WaitOne then throws, and the mutex is ours.
    try { $held = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) {
        # Never a silent night (review of PR 380, finding 4): a run wedged from an earlier night holds the lock, and
        # every night after it would end here with exit 0 and a log line nobody reads. M hears it, and it exits 5.
        Write-NightlyNetLine "another nightly run holds the lock: tonight runs nothing"
        $busy = Join-Path $ReportDir ($Date + "-BUSY.txt")
        [System.IO.File]::WriteAllText($busy, (ConvertTo-HordeNightlyText ("NIGHTLY NET " + $Date + ": NOT RUN, another nightly run still holds the lock (a run from an earlier night may be wedged). Log: " + $LogFile)) + "`n")
        [void](Send-NightlyReport $busy)
        exit 5
    }
    }
    # THE NET'S FIRST CLAIM ON THE HEAVY SLOT (tools/HeavySlot.ps1): on the night of 2026-11-05 another lane's rerun took
    # the slot between units and 10 of 476 Horde units ran. Held open by this process until its bisects are over and its report is written (T-0447), so it
    # cannot outlive a killed net. Before the first git call, so the claim stands from the night's first seconds. A suite
    # run (-AtTime or -HeavySlotScript) takes the machine's claim never; it may name one of its own.
    $claim = $null
    if ($NetClaimName -eq "" -and $AtTime -eq "" -and $HeavySlotScript -eq "") { $NetClaimName = "Global\HordeHeavySlot-NetClaim" }
    if (-not $Plan -and $NetClaimName -ne "") { $claim = New-Object System.Threading.Mutex($false, $NetClaimName); Write-NightlyNetLine ("first claim on the heavy slot taken: " + $NetClaimName) }
    $ctxs = @()
    foreach ($spec in $Repos) { $ctxs += (New-NightlyContext $spec) }
    # Fewest units first (core Get-HordeNightlyRepoOrder): the night of 2026-10-23 never reached the 2-unit repo.
    $counts = @($ctxs | ForEach-Object { @(Get-NightlyUnits $_).Count })
    $ctxs = @(@(Get-HordeNightlyRepoOrder -Counts $counts) | ForEach-Object { $ctxs[$_] })
    Write-NightlyNetLine ("order: " + (@($ctxs | ForEach-Object { $_.repo }) -join ", ") + "; memory floor " + (Get-NightlyFloorText @($ctxs | ForEach-Object { $_.kind })) + " (night floors 22:00 to 08:00, by day " + $MinFreeGB.ToString($Inv) + " GB free and " + $MinCommitHeadroomGB.ToString($Inv) + " GB commit headroom); slot wait " + $SlotWaitSeconds + " s, " + $ShortSlotWaitSeconds + " s after a memory give-up")
    # The bisect reserve is kept only when there is a merge to bisect over: with none in any repo (a first night has
    # none), no unit can be bisected, and the suite phase gets the whole night.
    $reserve = $(if (@($ctxs | ForEach-Object { @($_.merges) }).Count -gt 0) { $BisectReserveMinutes } else { 0 })
    if ($Plan) {
        foreach ($c in $ctxs) {
            Write-Host ("PLAN " + $c.repo + " (" + $c.kind + ") tip " + $c.tip.Substring(0, 8) + " last " + $(if ($c.state.lastTip -eq "") { "none" } else { $c.state.lastTip.Substring(0, 8) }) + ": " + @($c.merges).Count + " merges")
            foreach ($m in $c.merges) { Write-Host ("  merge " + (Format-HordeNightlyMerge -Merge $m) + " [" + $m.source + "]") }
            Write-Host ("  units: " + @(Get-NightlyUnits $c).Count)
            Write-Host ("  python: " + $(if (@($VenvRepos) -contains $c.repo) { "venv " + (Join-Path $c.dir "venv") + " (requirements.txt installed there, the shared python untouched)" } else { "the shared python on the PATH" }))
            foreach ($n in $c.notes) { Write-Host ("  note: " + $n) }
            $pf = Get-NightlyFloor $c.kind
            Write-Host ("  floor: " + $pf.freeGB.ToString($Inv) + " GB free, " + $pf.commitGB.ToString($Inv) + " GB commit headroom (" + $(if ($pf.night) { "night floor" } else { "day floor: -AtTime is outside 22:00 to 08:00" }) + ")")
        }
        # THE APPS, dry: what the closer would close now, and the Chrome restore setting (read only).
        if ($NoCloseApps) { Write-Host "PLAN apps: -NoCloseApps, nothing would be closed" }
        else {
            $dry = Close-HordeNightlyApps -Targets @(Select-HordeNightlyAppProcesses -Processes @(Get-Process) -Names (Get-HordeNightlyCloseAppNames)) -ForceNames (Get-HordeNightlyForceQuitAppNames) -DryRun
            Write-Host ("PLAN apps (named list: " + ((Get-HordeNightlyCloseAppNames) -join ", ") + "; force-quit only " + ((Get-HordeNightlyForceQuitAppNames) -join ", ") + "; only when idle " + $(try { (Get-HordeIdleConfig).idleSeconds } catch { "?" }) + " s, retry every " + $AppRetryMinutes + " min, graceful wait " + $AppCloseWaitSeconds + " s)")
            foreach ($l in @(Format-HordeNightlyAppLines -Result $dry)) { Write-Host ("  " + $l) }
        }
        Write-Host ("  " + (Get-HordeNightlyChromeRestore -UserDataDir (Get-NightlyChromeUserData)).text)
        # THE TIME BUDGET of the suite phase, from tonight's 22:00 (or now, inside the window). -AtTime is now, as for the floors.
        $real = $(if ($AtTime -ne "") { $now } else { Get-Date })
        $bStart = $(if (Test-HordeNightlyWindow -Now $real) { $real } else { $now.Date.AddHours(22) })
        $bRun = Get-HordeNightlyRunCutoff -Now $bStart -ReportReserveMinutes $ReportReserveMinutes
        $bSuite = $bRun.AddMinutes(-$reserve)
        $bUnits = 0; foreach ($c in $ctxs) { $bUnits += @(Get-NightlyUnits $c).Count + $(if ($c.kind -ceq "horde") { 1 } else { 0 }) }
        $bSecs = [int]($bSuite - $bStart).TotalSeconds
        $lastStart = { param($w) $x = $bSuite.AddSeconds(-$w); $y = $bRun.AddSeconds(-($w + $MinFitSeconds)); if ($y -lt $x) { $y } else { $x } }
        Write-Host ("PLAN time: suite phase " + $bStart.ToString("HH:mm") + " to " + $bSuite.ToString("HH:mm") + " = " + $bSecs + " s for " + $bUnits + " gate runs (units and guards) = " + [int]($bSecs / [math]::Max(1, $bUnits)) + " s each on average, gate wait included (bisect reserve " + $reserve + " min). A unit may start until " + (& $lastStart $SlotWaitSeconds).ToString("HH:mm") + " (" + (& $lastStart $ShortSlotWaitSeconds).ToString("HH:mm") + " on the short wait): its wait must end by " + $bSuite.ToString("HH:mm") + " and its run limit, " + $RunSeconds + " s or fitted down to no less than " + $MinFitSeconds + " s, by " + $bRun.ToString("HH:mm") + ".")
        exit 0
    }
    # T-0611: THE SPAWN TIMING, once, before the first unit. Never fails or blocks the night (the core function never throws, and this try is the second net).
    $spawnLines = @()
    if (-not $NoSpawnTiming -and ($SpawnerScript -ne "" -or ($AtTime -eq "" -and $HeavySlotScript -eq ""))) {
        try {
            $spArgs = @{ Shells = @(@{ name = "powershell"; exe = $Ps51 }, @{ name = "pwsh"; exe = (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe") }); HordeScript = $HordeScript }
            if ($SpawnerScript -ne "") { $spPath = $SpawnerScript; $spArgs.Spawner = { param($Exe, $ArgList) & $spPath -Exe $Exe -ArgList $ArgList }.GetNewClosure() }
            $spawnLines = @((Get-HordeNightlySpawnTiming @spArgs).line)
        } catch { $spawnLines = @(ConvertTo-HordeNightlyText ("SPAWN TIMING not measured: " + $_.Exception.Message)) }
        foreach ($sl in $spawnLines) { Write-NightlyNetLine $sl }
    }
    $suiteCutoff = $cutoff.AddMinutes(-$reserve)
    $script:NightCtxs = @($ctxs)
    foreach ($c in $ctxs) { Invoke-NightlyPhaseOne -Ctx $c -Cutoff $suiteCutoff -RunCutoff $cutoff }
    # The second tries after every repo's first pass (T-0504), then the counts and the compare.
    foreach ($c in $ctxs) { Invoke-NightlyPhaseOne -Ctx $c -Cutoff $suiteCutoff -RunCutoff $cutoff -Retries }
    foreach ($c in $ctxs) { Complete-NightlyUnrun $c; Complete-NightlyCompare $c }
    foreach ($c in $ctxs) { Invoke-NightlyBisect -Ctx $c -Cutoff $cutoff }

    $repoRows = @()
    # THE CHECKED RECORD (guards-checked.jsonl beside guards-owed.jsonl): which merges a guard run has covered. Said unknown ($null) when it cannot be read.
    $checkedShas = $null
    try {
        $checkedPath = Join-Path (Join-Path (Get-HordeHome) "merge") "guards-checked.jsonl"
        $checkedText = ""; if (Test-Path -LiteralPath $checkedPath) { $checkedText = [System.IO.File]::ReadAllText($checkedPath) }
        $checkedShas = Read-HordeNightlyCheckedShas -Text $checkedText
    } catch { Write-NightlyNetLine ("the guards-checked record could not be read: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))) }
    foreach ($c in $ctxs) {
        # The accepted reds in force tonight (core Get-HordeNightlyAcceptance): the stored set, or the seed the first night; a set missing after the seed
        # (the marker beside the state says it was made) is EMPTY, said in the report, never seeded again.
        $seededAt = Read-HordeNightlySeedMarker -StatePath $c.statePath
        $acceptance = Get-HordeNightlyAcceptance -Stored $c.state.acceptedReds -Compare $c.compare -Date $Date -SeededAt $seededAt
        $repoRows += [pscustomobject]@{ acceptedReds = $acceptance.accepted; baselineSet = $acceptance.baselineSet; acceptedDropped = $acceptance.dropped; seededAt = $seededAt
            uncheckedMerges = $(if ($null -eq $checkedShas) { $null } else { Get-HordeNightlyUncheckedMergeCount -Merges @($c.merges) -Checked $checkedShas }); repo = $c.repo; tip = $c.tip; lastTip = $c.state.lastTip; merges = $c.merges; guards = $c.guards
            suiteCount = (Get-HordeNightlyRunCount -Verdicts $c.verdicts); unrunCount = $c.unrun; compare = $c.compare; culprits = $c.culprits; notes = $c.notes; incomplete = $c.incomplete
            skipReasons = $c.skipReasons; pending = @($c.state.pending) }
    }
    $memory = [pscustomobject]@{ giveUps = $script:MemoryGiveUps; minFreeGB = (@($ctxs | ForEach-Object { $_.kind } | Select-Object -Unique | ForEach-Object { $_ + " " + (Get-NightlyFloor $_).freeGB.ToString($Inv) }) -join ", "); minCommitGB = (Get-NightlyFloor $ctxs[0].kind).commitGB.ToString($Inv); holders = @($script:MemoryHolders) }
    # T-0562: THE POSTMERGE-NET STATUS, DECIDED FIRST AND POSTED AFTER THE REPORT IS ON DISK (review of PR 530). Here the rows are judged and the tokens
    # read (core New-HordeNightlyStatusPlan: nothing is sent), and the report says what was decided and "posting next". Only after the report file is
    # written does anything go out, so a night that fails before or while writing its report posts nothing. Nothing is posted by a suite run (no real
    # GitHub from a suite) unless it brings its own sender, nor by a person's -Only or -Limit run (a partial night says nothing of the sha).
    $statusPlan = @()
    $statusLines = @()
    if (@($Only).Count -gt 0 -or $Limit -gt 0) { $statusLines = @("postmerge-net: a subset run (-Only or -Limit): no commit status posted") }
    elseif (($AtTime -ne "" -or $HeavySlotScript -ne "") -and $StatusSender -eq "") { $statusLines = @("postmerge-net: a suite run (-AtTime or -HeavySlotScript) with no -StatusSender: no commit status posted") }
    else {
        try { $statusPlan = @(New-HordeNightlyStatusPlan -Rows $repoRows -ReportName ($Date + ".txt") -TokenDir $StatusTokenDir -CoverageFloorPercent $CoverageFloorPercent); $statusLines = @($statusPlan | ForEach-Object { $_.line }) }
        catch { $statusPlan = @(); $statusLines = @("postmerge-net: NOT posted: " + (Get-HordeNightlyStatusErrorText -ErrorRecord $_ -Token "")) }
    }
    foreach ($sl in $statusLines) { Write-NightlyNetLine $sl }
    # T-0588: THE STALE-METER ALARM (core Get-HordeNightlyMeterLines). The night runs from its own task, so it can say what the meter's
    # own schedule cannot: that the meter stopped. A suite run (-AtTime or -HeavySlotScript) reads no real meter unless it is given -MeterCli.
    $meterLines = @()
    $meterCliPath = $MeterCli
    if ($meterCliPath -eq "" -and $AtTime -eq "" -and $HeavySlotScript -eq "") { $meterCliPath = Join-Path (Split-Path -Parent $PSScriptRoot) "fleet-metrics\cli.mjs" }
    if ($meterCliPath -ne "") {
        try { $meterLines = @(Get-HordeNightlyMeterLines -Read (Read-HordeNightlyMeterStatus -CliPath $meterCliPath -HordeHome (Get-HordeHome)) -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())) }
        catch { $meterLines = @("FLEET METER: its data age could not be checked (" + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message)) + ")") }
        foreach ($ml in $meterLines) { Write-NightlyNetLine $ml }
    }
    $body = New-HordeNightlyReport -Date $Date -Repos $repoRows -Memory $memory -AppLines @($script:AppCloser.lines) -CoverageFloorPercent $CoverageFloorPercent -StatusLines $statusLines -MeterLines $meterLines -SpawnLines $spawnLines
    $thin = @(Get-HordeNightlyCoverageFindings -Repos $repoRows -FloorPercent $CoverageFloorPercent)
    if ($thin.Count -gt 0) { Write-NightlyNetLine ("below the coverage floor of " + $CoverageFloorPercent + " percent: " + ($thin -join ", ")) }
    # T-0577: the report file holds the WHOLE report, never cut. The tell sends a mail copy beside it, cut by priority to the mail size limit.
    $file = Join-Path $ReportDir ($Date + ".txt")
    $mailFile = Get-HordeNightlyMailPath -ReportPath $file
    [System.IO.File]::WriteAllText($file, $body + "`n")
    $tellFile = Write-NightlyMailCopy -Body $body -File $file -MailFile $mailFile
    Write-NightlyNetLine ("report written: " + $file)
    # Released here, after the bisects and the report (T-0447): the night of 2026-11-08 released it before its bisects, two
    # lanes' retry loops took the slot within a second, and the night's only bisect gave up after 900 s. A bisect step may
    # start only if it ends by the run cutoff (07:15), and its gate ends it at its run limit, so the claim is gone by then.
    if ($null -ne $claim) { $claim.Dispose(); $claim = $null; Write-NightlyNetLine "bisects and report done: first claim on the heavy slot released" }
    # THE POST (T-0562), after the report file is written and before the tell: send what was decided, log each line, and rewrite the report with what
    # happened (posted, NOT posted and why). Never throws, so a failed post, or a report that cannot be rewritten, never fails the night.
    # THE STATE IS SAVED BEFORE ANYTHING IS POSTED (review 2): a status on a sha that the saved state does not back (the accepted set, the verdicts) must not
    # outlive a failed save. The save below runs again after the tell, from the same inputs, with whether M was told.
    if (@($statusPlan | Where-Object { "" + $_.token -ne "" }).Count -gt 0) {
        $earlySaved = $true
        for ($i = 0; $i -lt $ctxs.Count; $i++) {
            try { Save-NightlyState -Ctx $ctxs[$i] -Row $repoRows[$i] -Told $false }
            catch { $earlySaved = $false; Write-NightlyNetLine ("state of " + $ctxs[$i].repo + " could not be saved: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message)) + ": no commit status posted") }
        }
        if (-not $earlySaved) { $statusPlan = @() }
    }
    if (@($statusPlan | Where-Object { "" + $_.token -ne "" }).Count -gt 0) {
        $statusSend = $null
        if ($StatusSender -ne "") { $senderPath = $StatusSender; $statusSend = { param($Uri, $Headers, $Body, $TimeoutSeconds) & $senderPath -Uri $Uri -Headers $Headers -Body $Body -TimeoutSeconds $TimeoutSeconds }.GetNewClosure() }
        $postLines = @()
        try { $postLines = @(Send-HordeNightlyStatusPlan -Plan $statusPlan -Sender $statusSend -ApiBase $StatusApiBase) }
        catch { $postLines = @("postmerge-net: NOT posted: " + (Get-HordeNightlyStatusErrorText -ErrorRecord $_ -Token "")) }
        foreach ($pl in $postLines) { Write-NightlyNetLine $pl }
        try {
            $body = New-HordeNightlyReport -Date $Date -Repos $repoRows -Memory $memory -AppLines @($script:AppCloser.lines) -CoverageFloorPercent $CoverageFloorPercent -StatusLines $postLines -MeterLines $meterLines -SpawnLines $spawnLines
            [System.IO.File]::WriteAllText($file, $body + "`n")
            $tellFile = Write-NightlyMailCopy -Body $body -File $file -MailFile $mailFile
        } catch { Write-NightlyNetLine ("the report could not be rewritten with the status result: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))) }
    }
    # The state is ALWAYS saved (review of PR 380, finding 2): tonight's verdicts and tip are test facts whether or not M
    # heard them. What M did not hear is kept apart, pending, and re-listed in every report until a tell succeeds. Each
    # repo's save is its own try: one that throws after the tell must not turn a delivered report into a FAILED night.
    $told = Send-NightlyReport $tellFile $file
    if ($told -ne 0) { Write-NightlyNetLine "the report was not told: tonight's findings stay pending and the next report lists them again" }
    $saved = $true
    for ($i = 0; $i -lt $ctxs.Count; $i++) {
        try { Save-NightlyState -Ctx $ctxs[$i] -Row $repoRows[$i] -Told ($told -eq 0) }
        catch { $saved = $false; Write-NightlyNetLine ("report " + $(if ($told -eq 0) { "sent" } else { "not sent" }) + ", but the state of " + $ctxs[$i].repo + " was not saved: " + $_.Exception.Message) }
    }
    if ($told -ne 0) { exit $told }
    if (-not $saved) { exit 1 }
    # 6: the night ran and was told, but ran too little to count (core Get-HordeNightlyCoverageFindings).
    if ($thin.Count -gt 0) { exit 6 }
    exit 0
} catch {
    # A failed night must never be silent: one plain line to M, and the same line in the report folder.
    $why = ConvertTo-HordeNightlyText ("" + $_.Exception.Message)
    if ($why.Length -gt 400) { $why = $why.Substring(0, 400) }
    Write-NightlyNetLine ("the nightly net FAILED: " + $why)
    if (-not $Plan) {
        $body = "NIGHTLY NET " + $Date + ": FAILED, the night did not complete and tonight's tests say nothing. Error: " + $why + ". Log: " + $LogFile
        # The report folder may be what failed: the temp path is the second place to write the line M is told.
        $sent = $false
        foreach ($dir in @($ReportDir, (Join-Path ([System.IO.Path]::GetTempPath()) "horde-nightly-fallback"))) {
            try {
                [void][System.IO.Directory]::CreateDirectory($dir)
                $file = Join-Path $dir ($Date + "-FAILED.txt")
                [System.IO.File]::WriteAllText($file, (ConvertTo-HordeNightlyText $body) + "`n")
                [void](Send-NightlyReport $file); $sent = $true; break
            } catch { Write-NightlyNetLine ("could not report the failure from " + $dir + ": " + $_.Exception.Message) }
        }
        if (-not $sent) { Write-NightlyNetLine "M was not told of the failure" }
    }
    exit 1
} finally {
    if ($held -and $null -ne $mutex) { try { $mutex.ReleaseMutex() } catch { } }
}
