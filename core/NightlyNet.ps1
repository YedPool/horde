# core/NightlyNet - the pure and injectable parts of the nightly net (tools/NightlyNet.ps1). T-0331.
#
# THE FOUNDER'S RULE (2026-10-22): merges no longer wait for test runs during the day. ONE nightly run per
# repo covers the whole day's merges and reports to M by 07:30, naming the merge behind each new red. This
# file holds what that run DECIDES; the orchestrator holds what it DOES (clones, slot runs, the tell).
#
#   - the night window: starts at 22:00 or later, every unit of work must be over by 07:30 (T-0655: it was 06:30 until 2026-12-29, when 29 units of the night of 12-28 were not tried);
#   - the day's merges: the first-parent merge commits of main since the last nightly run (git), labelled
#     with the pull request, task and lane from HORDE_HOME\merge\guards-owed.jsonl when the merge command
#     recorded them. Git is the truth for WHICH merges; the owed file only says more about them;
#   - the verdicts: a unit (a suite file in a shell, or a pytest node) is NEWLY RED when it is red now and was
#     green last night. A unit red last night too is STILL RED: reported, never bisected (its merge is
#     older than the day). A unit with no verdict from last night is NEW: reported as red, not bisected;
#   - the bisect: over the day's merges only (oldest first), binary search for the first merge at which the
#     unit is red, knowing the last night's tip was green and tonight's tip is red. A unit that is
#     not red at the tip when asked again is FLAKY, not blamed on a merge;
#   - the report: plain ASCII with no double quote, semicolon or angle bracket (the fleet's mail line is
#     parsed by a shell first).
#
# EVERYTHING IMPURE IS INJECTED (the clock, git, the test runner, the tell), so test/test-nightly-net.ps1
# needs no real wait, slot or repository. No Set-StrictMode here: this file is dot-sourced.

. (Join-Path $PSScriptRoot "JsonText.ps1")
. (Join-Path $PSScriptRoot "TaskBoundary.ps1")

function ConvertTo-HordeNightlyText {
    # One line of text safe for a tell: ASCII only, and no double quote, semicolon, angle bracket, backtick,
    # dollar sign or line break. Each is replaced by a character that keeps it readable.
    param([string]$Text)
    $t = "" + $Text
    $t = $t -replace "[`r`n`t]+", " "
    $t = $t.Replace('"', "'").Replace(";", ",").Replace("<", "(").Replace(">", ")").Replace('`', "'").Replace('$', "S")
    $t = $t -replace "[^\x20-\x7E]", "?"
    return ($t -replace "\s{2,}", " ").Trim()
}

function Test-HordeNightlyWindow {
    # May a nightly run START now? From StartHour (22) until the deadline hour:minute (07:30), local.
    param([datetime]$Now, [int]$StartHour = 22, [int]$EndHour = 7, [int]$EndMinute = 30)
    $m = $Now.Hour * 60 + $Now.Minute
    $end = $EndHour * 60 + $EndMinute
    return ($m -ge $StartHour * 60 -or $m -lt $end)
}

function Get-HordeNightlyNightLabel {
    # The label (yyyy-MM-dd) of the night a moment belongs to: the date the night BEGAN, so 00:00 to 07:29 belong to the
    # day before (T-0397). The net labels its log, reports and state with this and the watcher judges a night by it, so
    # the two cannot disagree: before, a run started at 01:00 was labelled with the next day and the watcher read a
    # NOT STARTED. A moment from 07:30 to 21:59 is labelled with its own date (a refused start is named by that day).
    param([datetime]$Time, [int]$EndHour = 7, [int]$EndMinute = 30)
    $d = $Time.Date
    if ($Time -lt $d.AddHours($EndHour).AddMinutes($EndMinute)) { $d = $d.AddDays(-1) }
    return $d.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-HordeNightlyTaskBoundary {
    # The StartBoundary of the scheduled task's daily trigger for a date: WALL-CLOCK time, no offset and no Z
    # (T-0397). An offset pins one UTC instant, so the task registered with -05:00 on 10-23 fired at 21:00 on the
    # nights after the clocks changed (11-01 to 11-03) and the run refused itself. No offset means 22:00 local, always.
    param([datetime]$Date, [int]$Hour = 22, [int]$Minute = 0)
    return (Get-HordeTaskWallClockBoundary -Time $Date.Date.AddHours($Hour).AddMinutes($Minute))
}

function Get-HordeNightlyDeadline {
    # The 07:30 this night ends at: the next one at or after Now (a Now before 07:30 means today's).
    param([datetime]$Now, [int]$EndHour = 7, [int]$EndMinute = 30)
    $today = $Now.Date.AddHours($EndHour).AddMinutes($EndMinute)
    if ($Now -lt $today) { return $today }
    return $today.AddDays(1)
}

function Get-HordeNightlyRunCutoff {
    # The time every RUN must be over by: the night's deadline less -ReportReserveMinutes (15), which are kept for the
    # report, the tell (with its retries) and the save. Runs used to end exactly at the deadline, so a task stopped at its
    # deadline limit could die before the tell, a silent night (review of PR 380, finding 10).
    param([datetime]$Now, [int]$ReportReserveMinutes = 15, [int]$EndHour = 7, [int]$EndMinute = 30)
    return (Get-HordeNightlyDeadline -Now $Now -EndHour $EndHour -EndMinute $EndMinute).AddMinutes(-[math]::Max(0, $ReportReserveMinutes))
}

function ConvertTo-HordeNightlyBisectAnswer {
    # A unit's verdict at one bisect step as Find-HordeNightlyCulprit's answer: $true red, $false green or absent (the
    # suite is not in that commit yet), $null anything else, so the search stops inconclusive. A SKIP is $null: the
    # suite said nothing at that commit, and taking it as green moved the search past it to a later, innocent merge
    # (review of PR 380, finding 9).
    param([string]$Verdict)
    if ($Verdict -ceq "red") { return $true }
    if ($Verdict -ceq "green" -or $Verdict -ceq "absent") { return $false }
    return $null
}

function Test-HordeNightlyMayStartRun {
    # May a slot run of up to RunSeconds start now and still be over by the cutoff? A run is killed at its
    # own limit, so the worst case is Now plus RunSeconds.
    param([datetime]$Now, [datetime]$Cutoff, [int]$RunSeconds)
    return ($Now.AddSeconds($RunSeconds) -le $Cutoff)
}

function Test-HordeNightlyMemoryGiveUp {
    # Did this gate give up waiting for memory (free memory, or commit headroom)? Its own words say so
    # (tools/HeavySlot.ps1); exit 125 alone does not, as 125 is also a slot that was not had.
    param([string]$Gate)
    return (("" + $Gate) -match 'heavy-slot: gave up after \d+ s waiting for [0-9.]+ GB of (free memory|commit headroom)')
}

function Update-HordeNightlyMemoryShort {
    # FAIL FAST (2026-10-24). On the night of 2026-10-23 every gate waited the full 900 s for memory the box never
    # had, so only 25 units were even tried and the second repo never got a turn. After one memory give-up the
    # night is SHORT ON MEMORY and later gates wait only the short wait; the first gate that gets its memory (its
    # "heavy-slot: running" line) ends that, and the normal wait returns. Any other gate leaves it as it was.
    param([bool]$Short, [string]$Gate)
    if (Test-HordeNightlyMemoryGiveUp -Gate $Gate) { return $true }
    if (("" + $Gate) -match '(?m)^heavy-slot: running ') { return $false }
    return $Short
}

function Get-HordeNightlySlotWait {
    # The slot wait in force: -Short while the night is short on memory (never longer than -Normal), else -Normal.
    param([bool]$MemoryShort, [int]$Normal, [int]$Short)
    if ($MemoryShort) { return [math]::Min($Normal, $Short) }
    return $Normal
}

function Get-HordeNightlyNightFloors {
    # THE NIGHT FLOORS, the one place they are set (founder's YES, 2026-10-26). On the nights of 2026-10-23 and
    # 2026-10-25 free memory was 1.1 to 2.5 GB all night and the 4.5 GB floor ran 0 of 462 units; a horde suite
    # file was measured at 0.1 to 0.4 GB peak, so 1 GB free covers one with room, and the whole pytest run
    # of the Python repo gets 2.5 GB. Commit headroom (commit limit less commit charge) 1 GB for every kind.
    # Keys are the -Repos kinds; the guards are a horde run.
    return @{ freeGB = @{ horde = 1.0; pytest = 2.5 }; commitGB = 1.0; startHour = 22; endHour = 8 }
}

function Get-HordeNightlyMemoryFloor {
    # The floor a gate of this repo kind is given now: { freeGB; commitGB; night }. Inside the night hours
    # (22:00 to 08:00, Get-HordeNightlyNightFloors: whole hours, so the 07:30 end of the window is covered) the night floor of the kind; outside them the day floor the
    # caller passes (-MinFreeGB, -MinCommitHeadroomGB of tools/NightlyNet.ps1), so nothing changes by day. A
    # kind with no night floor keeps the day floor.
    param([datetime]$Now, [string]$Kind, [double]$DayFreeGB, [double]$DayCommitGB)
    $f = Get-HordeNightlyNightFloors
    $h = $Now.Hour
    $night = ($h -ge $f.startHour -or $h -lt $f.endHour)
    if (-not $night -or -not $f.freeGB.ContainsKey($Kind)) { return [pscustomobject]@{ freeGB = $DayFreeGB; commitGB = $DayCommitGB; night = $false } }
    return [pscustomobject]@{ freeGB = [double]$f.freeGB[$Kind]; commitGB = [double]$f.commitGB; night = $true }
}

function Test-HordeNightlyMayStartSuiteRun {
    # May a run of the full-suite phase start now? Before 2026-10-26 a unit needed Now + its slot wait + its whole
    # -RunSeconds (1500) before the SUITE cutoff (07:15 less the 90 min bisect reserve), so the last 1620 s of the
    # phase started nothing (2026-10-25: the last unit was tried at 04:18), though units take a minute or so. Now
    # it may start while Now + its slot wait is before the suite cutoff, as long as its worst case (wait plus
    # RunSeconds) still ends by the RUN cutoff: a long unit eats into the bisect reserve, never past 07:15.
    param([datetime]$Now, [datetime]$SuiteCutoff, [datetime]$RunCutoff, [int]$WaitSeconds, [int]$RunSeconds)
    return ((Get-HordeNightlySuiteRunSeconds -Now $Now -SuiteCutoff $SuiteCutoff -RunCutoff $RunCutoff -WaitSeconds $WaitSeconds -RunSeconds $RunSeconds -MinSeconds $RunSeconds) -gt 0)
}

function Get-HordeNightlySuiteRunSeconds {
    # The run limit a unit of the suite phase is given if it starts now, or 0 when it may not start. It may start
    # while its wait ends by the suite cutoff. It gets -RunSeconds when that still ends by the run cutoff; near the
    # end it gets what is left, if that is at least -MinSeconds (a per-unit limit FITTED to the night: a horde
    # suite file takes well under 600 s, the longest measured about 540 s, so a 1500 s reservation kept the last 25
    # minutes of the night idle). A unit past its fitted limit is ended and reported unrun, never green.
    param([datetime]$Now, [datetime]$SuiteCutoff, [datetime]$RunCutoff, [int]$WaitSeconds, [int]$RunSeconds, [int]$MinSeconds = 600)
    if ($Now.AddSeconds($WaitSeconds) -gt $SuiteCutoff) { return 0 }
    $left = [int][math]::Floor(($RunCutoff - $Now).TotalSeconds - $WaitSeconds)
    if ($left -ge $RunSeconds) { return $RunSeconds }
    if ($left -ge [math]::Min($MinSeconds, $RunSeconds)) { return $left }
    return 0
}

function Read-HordeNightlyMemoryHolders {
    # The memory holders a gate listed when it gave up (core/HeavySlotAcquire.ps1 Get-HordeHeavySlotMemoryHolders):
    # [{ name; count; gb }], in the gate's order (largest first).
    param([string]$Gate)
    $out = @()
    foreach ($m in [regex]::Matches(("" + $Gate), '(?m)^heavy-slot: memory held by (.+?), (\d+) processes, ([0-9.]+) GB\s*$')) {
        $out += [pscustomobject]@{ name = $m.Groups[1].Value; count = [int]$m.Groups[2].Value; gb = [double]::Parse($m.Groups[3].Value, [System.Globalization.CultureInfo]::InvariantCulture) }
    }
    return @($out)
}

function Get-HordeNightlyRepoOrder {
    # THE ORDER THE REPOS RUN IN (2026-10-24): fewest units first, ties in the order given. On the night of
    # 2026-10-23 horde (484 units) ran first and the pytest repo (2 units) never got a turn. A small repo first
    # costs the big one at most its few runs; the big one first can take the whole night. -Counts are the units
    # per repo in -Repos order; the answer is their indexes in run order.
    param([int[]]$Counts)
    $c = @($Counts)
    $idx = @(0..($c.Count - 1) | Where-Object { $c.Count -gt 0 })
    return @($idx | Sort-Object -Property @{ Expression = { $c[$_] } }, @{ Expression = { $_ } })
}

function Get-HordeNightlyRunCount {
    # How many units RAN: every verdict but unrun and skipped. A gate that exits 125, 127, 128 or 71 ran nothing, and on
    # the night of 2026-10-23 the report said "units run: 24" when all 24 had exited 125 (it counted every verdict). A
    # unit SKIPPED because the night lacks what it needs (Get-HordeNightlySkipReason) never ran either, and neither did one that skipped ITSELF
    # (exit 3, "skip"): the commit status counts a night by what ran, so a skip must not stand in for a run (T-0562, review 2).
    param($Verdicts)
    $n = 0
    foreach ($k in @($Verdicts.Keys)) { $v = "" + $Verdicts[$k]; if ($v -cne "unrun" -and $v -cne "skipped" -and $v -cne "skip") { $n++ } }
    return $n
}

# WHAT A UNIT NEEDS FROM THE NIGHT (T-0331, 2026-10-27). On the night of 2026-10-26, 14 horde units were red only because
# the scheduled task (non-elevated) lacked something, not because the code was wrong: the privilege to make a symbolic
# link (decisions-store, files-cli, files-deny, files-store), an elevated token (setup-store-folder: a folder only
# SYSTEM and Administrators may list cannot be removed without one), WSL (the multiplexer host's isolation suite), and a
# wezfleet checkout (roles' drift check), each in both shells. A suite DECLARES such a need in its own header, one line:
#     # nightly-needs: symlink, elevated
# so the need sits beside the code that has it and a grep for "nightly-needs:" lists them all (as names.txt and the
# suites' own headers carry their facts, not a list kept elsewhere). The runner probes each need once a night and marks
# a unit whose need is not met SKIPPED with the reason: not red, not green, and said in the report.
function Get-HordeNightlyNeedNames {
    # The needs the runner can probe (tools/nightly/Probes.ps1). Any other name is answered "no probe" and skipped.
    return @("symlink", "elevated", "wsl", "wezfleet-repo")
}

function Read-HordeNightlyNeeds {
    # The needs a suite file declares: its "# nightly-needs: a, b" lines, read from the LEADING COMMENT BLOCK only (up to
    # the first line that is neither blank nor a # comment), so a string later in a suite that holds the same words is
    # never a declaration. A name is lower-case letters, digits and dashes; a line that starts a declaration but is not
    # of that shape is the need "malformed", which no probe answers, so its unit is skipped and the reason names it,
    # never run as if it had declared nothing.
    param([string[]]$Lines)
    $needs = @()
    foreach ($l in @($Lines)) {
        $t = ("" + $l).Trim()
        if ($t -eq "") { continue }
        if (-not $t.StartsWith("#")) { break }
        if ($t -notmatch '^#\s*nightly-needs\s*:') { continue }
        $m = [regex]::Match($t, '^#\s*nightly-needs:\s*([a-z0-9-]+(?:\s*,\s*[a-z0-9-]+)*)\s*$')
        if (-not $m.Success) { $needs += "malformed"; continue }
        foreach ($n in ($m.Groups[1].Value -split ",")) { $needs += $n.Trim() }
    }
    return @($needs | Select-Object -Unique)
}

function Get-HordeNightlySkipReason {
    # Why a unit is SKIPPED tonight, or "" when it runs. -Needs: Read-HordeNightlyNeeds. -Probes: the night's probe
    # answers, a hashtable name -> { ok; why }. A need whose probe says ok is met; any other need (probe false, or no
    # probe answer at all) is not, and the reason names each unmet need with its probe's why.
    param([string[]]$Needs, [hashtable]$Probes)
    $why = @()
    foreach ($n in @($Needs | Where-Object { "" + $_ -ne "" })) {
        $p = $null; if ($null -ne $Probes -and $Probes.ContainsKey($n)) { $p = $Probes[$n] }
        if ($null -eq $p) { $why += ("needs " + $n + ", which no probe answers"); continue }
        if ($p.ok -eq $true) { continue }
        $w = "" + $p.why; if ($w -eq "") { $w = "the probe said no" }
        $why += ("needs " + $n + ": " + $w)
    }
    return ($why -join ", and ")
}

function Read-HordeNightlyOwed {
    # The lines of guards-owed.jsonl for one repo: { entries; bad } - entries are objects with mergeSha, pr,
    # task, by, at, firstParent...; bad counts lines that were not JSON objects (skipped, said in the report).
    param([string[]]$Lines, [string]$Repo)
    $entries = @(); $bad = 0
    foreach ($l in @($Lines)) {
        if ("" + $l -eq "" -or ("" + $l).Trim() -eq "") { continue }
        $o = $null
        try { $o = ConvertFrom-HordeJson ("" + $l) } catch { $o = $null }
        if ($null -eq $o -or $o -isnot [pscustomobject]) { $bad++; continue }
        $r = ""; if ($o.PSObject.Properties["repo"]) { $r = "" + $o.repo }
        if ($Repo -ne "" -and $r -ne "" -and $r -ine $Repo) { continue }
        $entries += $o
    }
    return [pscustomobject]@{ entries = @($entries); bad = $bad }
}

function Get-HordeNightlyMerges {
    # The day's merges, OLDEST FIRST: [{ sha; subject; pr; task; by; source }].
    # -GitLines are `git log --first-parent --reverse --format=%H<TAB>%s <last>..<tip>` lines, so git decides which
    # merges there were. -Owed is Read-HordeNightlyOwed's answer: an entry for the same merge sha only adds its
    # pull request, task and lane. A first-parent commit that is not a merge (a direct push) is a merge-sized
    # change of main all the same and is listed.
    param([string[]]$GitLines, $Owed = $null)
    $byRef = @{}
    if ($null -ne $Owed) {
        foreach ($e in @($Owed.entries)) {
            $s = ""; if ($e.PSObject.Properties["mergeSha"]) { $s = ("" + $e.mergeSha).ToLowerInvariant() }
            if ($s -ne "") { $byRef[$s] = $e }
        }
    }
    $out = @()
    foreach ($l in @($GitLines)) {
        $parts = ("" + $l) -split "`t", 2
        $sha = $parts[0].Trim().ToLowerInvariant()
        if ($sha -notmatch '^[0-9a-f]{7,40}$') { continue }
        $subject = ""; if ($parts.Count -gt 1) { $subject = $parts[1].Trim() }
        $pr = ""; $task = ""; $by = ""; $source = "git"
        $hit = $null
        foreach ($k in @($byRef.Keys)) { if ($k.StartsWith($sha) -or $sha.StartsWith($k)) { $hit = $byRef[$k]; break } }
        if ($null -ne $hit) {
            $source = "owed"
            foreach ($f in @("pr", "task", "by")) { if ($hit.PSObject.Properties[$f]) { Set-Variable -Name $f -Value ("" + $hit.$f) } }
        }
        if ($pr -eq "") { $m = [regex]::Match($subject, 'Merge pull request #(\d+)'); if ($m.Success) { $pr = $m.Groups[1].Value } }
        $out += [pscustomobject]@{ sha = $sha; subject = $subject; pr = $pr; task = $task; by = $by; source = $source }
    }
    return @($out)
}

function Compare-HordeNightlyVerdicts {
    # Now against last night, per unit. -Now: unit -> "green" | "red" | "skip" | "skipped" | "unrun" | "hung". -Last: unit -> "green" | "red" | ...
    # Answer: { newlyRed; stillRed; newRed; fixed; unrun; hung; skipped } as sorted unit names. unrun (the slot was never
    # had, or the night ran out) says nothing either way and leaves the old verdict to stand. hung (it ran past its limit
    # at the tip) is a finding of its own: reported every night it hangs, never bisected. skipped (the night lacks what
    # the unit needs) is listed apart: never green, never fixed.
    param($Now, $Last)
    $newly = @(); $still = @(); $new = @(); $fixed = @(); $unrun = @(); $hung = @(); $skipped = @(); $selfSkip = @(); $skipRed = @(); $skipGreen = @(); $skippedRed = @()
    foreach ($u in (@($Now.Keys) | Sort-Object)) {
        $v = "" + $Now[$u]
        $was = ""; if ($Last.ContainsKey($u)) { $was = "" + $Last[$u] }
        if ($v -ceq "unrun") { $unrun += $u; continue }
        if ($v -ceq "skipped") { $skipped += $u; if ($was -ceq "red") { $skippedRed += $u }; continue }
        # A unit that skipped ITSELF (exit 3) says nothing of the code; if it was red last night that red is unverified (T-0562: the status errors).
        if ($v -ceq "skip") { $selfSkip += $u; if ($was -ceq "red") { $skipRed += $u } elseif ($was -ceq "green") { $skipGreen += $u }; continue }
        if ($v -ceq "hung") { $hung += $u; continue }
        if ($v -ceq "red") {
            if ($was -ceq "green") { $newly += $u } elseif ($was -ceq "red") { $still += $u } else { $new += $u }
        } elseif ($v -ceq "green" -and $was -ceq "red") { $fixed += $u }
    }
    return [pscustomobject]@{ newlyRed = @($newly); stillRed = @($still); newRed = @($new); fixed = @($fixed); unrun = @($unrun); hung = @($hung); skipped = @($skipped); selfSkipped = @($selfSkip); skipWasRed = @($skipRed); skipWasGreen = @($skipGreen); skippedWasRed = @($skippedRed) }
}

function Find-HordeNightlyCulprit {
    # Which of the day's merges first made a unit red? -Merges oldest first (their shas); -IsRed is
    # param($sha): $true when the unit is red with that merge checked out, $false when green, $null when it
    # could not be told (the run did not happen). The last night's tip (before the first merge) was green and the tip
    # (the last merge) is red, and that is CHECKED first: a tip that is not red now is "flaky". A bisect that gets
    # an unreadable answer ends "inconclusive" with what it knew. -MaxRuns caps the runs (the tip check counts).
    # -Base, last night's tip, is then RUN AGAIN rather than taken as green (T-0465): on 2026-11-11 the box's sessions
    # turned elevated, a unit went red at every commit, and the first merge of the day (PR 494) was named. Red there
    # too is "base-red": none of the day's merges did it. An empty -Base (no last tip known) keeps the old assumption.
    # { state = "found" | "flaky" | "base-red" | "inconclusive" | "capped" | "none"; sha; runs; between }
    #   between: when not found, the pair (last known green sha or "" , first known red sha) the search had narrowed to;
    #   for base-red, (the base, "").
    param([string[]]$Merges, [scriptblock]$IsRed, [int]$MaxRuns = 40, [string]$Base = "")
    $m = @($Merges)
    $runs = 0
    if ($m.Count -eq 0) { return [pscustomobject]@{ state = "none"; sha = ""; runs = 0; between = @("", "") } }
    $tip = $m[$m.Count - 1]
    $runs++
    $r = & $IsRed $tip
    if ($null -eq $r) { return [pscustomobject]@{ state = "inconclusive"; sha = ""; runs = $runs; between = @("", $tip) } }
    if (-not $r) { return [pscustomobject]@{ state = "flaky"; sha = ""; runs = $runs; between = @("", $tip) } }
    if ($Base -ne "") {
        if ($runs -ge $MaxRuns) { return [pscustomobject]@{ state = "capped"; sha = ""; runs = $runs; between = @("", $tip) } }
        $runs++
        $r = & $IsRed $Base
        if ($null -eq $r) { return [pscustomobject]@{ state = "inconclusive"; sha = ""; runs = $runs; between = @("", $tip) } }
        if ($r) { return [pscustomobject]@{ state = "base-red"; sha = ""; runs = $runs; between = @($Base, "") } }
    }
    $lo = -1                  # index of the last merge known green (-1: the last night's tip)
    $hi = $m.Count - 1         # index of the first merge known red
    while ($hi - $lo -gt 1) {
        $mid = [int][math]::Floor(($lo + $hi) / 2)
        if ($runs -ge $MaxRuns) { return [pscustomobject]@{ state = "capped"; sha = ""; runs = $runs; between = @($(if ($lo -ge 0) { $m[$lo] } else { "" }), $m[$hi]) } }
        $runs++
        $r = & $IsRed $m[$mid]
        if ($null -eq $r) { return [pscustomobject]@{ state = "inconclusive"; sha = ""; runs = $runs; between = @($(if ($lo -ge 0) { $m[$lo] } else { "" }), $m[$hi]) } }
        if ($r) { $hi = $mid } else { $lo = $mid }
    }
    return [pscustomobject]@{ state = "found"; sha = $m[$hi]; runs = $runs; between = @($(if ($lo -ge 0) { $m[$lo] } else { "" }), $m[$hi]) }
}

function Get-HordeNightlyGuardsStopLine {
    # T-0347 round 4: the ONE SHORT LINE that says a guard walk stopped at its budget, from the -Json last line's walkStopped count; "" when none
    # did or the line cannot be read. guards-wrap.ps1 PRINTS it as a line of its own just before its state line: the notice the net builds keeps
    # only the last 10 lines of the wrapper's output cut to their last 700 characters, so what is only in the answer's .text, or near the front of
    # the long -Json line, never reached it (round 3). Short on purpose: it must fit in what the cut leaves beside the state line.
    param([string[]]$Lines)
    $non = @(@($Lines) | Where-Object { "" + $_ -ne "" -and ("" + $_).Trim() -ne "" })
    if ($non.Count -eq 0) { return "" }
    $o = $null
    try { $o = ConvertFrom-HordeJson ("" + $non[$non.Count - 1]).Trim() } catch { $o = $null }
    if ($null -eq $o -or $o -isnot [pscustomobject]) { return "" }
    if (-not $o.PSObject.Properties["walkStopped"]) { return "" }
    if (($o.walkStopped -isnot [int] -and $o.walkStopped -isnot [long]) -or $o.walkStopped -le 0) { return "" }
    return ("A GUARD WALK STOPPED AT ITS BUDGET in " + $o.walkStopped + " red(s): the merge named may no longer be the cause, and the later merges stay owed to the next night (see the nightly report)")
}

function Get-HordeNightlyGuardsNoticeText {
    # The text the net keeps of the guards wrapper's output: its last 10 non-empty lines joined with " | ", cut to the last 700 characters
    # (tools/NightlyNet.ps1; moved here in T-0347 round 4 so a test can run the real builder).
    param([string]$Output)
    $text = (("" + $Output) -split "`r?`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -Last 10) -join " | "
    if ($text.Length -gt 700) { $text = $text.Substring($text.Length - 700) }
    return $text
}

function Get-HordeNightlyGuardsAnswer {
    # What `horde merge -RunOwed -Repo X -Json` said (F's shape, PR 375): the PROCESS exits 0 (green or nothing
    # owed) or 1 (red or could not run); 2 means a bad command line, which is also what a horde without the verb
    # gives. The real split is the exit field of the -Json LAST line: 0 green, 1 red, 2 could not run. So:
    # a process exit of 2 (or any other than 0 or 1), a missing last line, a line that is not a JSON object, or an
    # exit field that is not 0, 1 or 2 is COULD NOT RUN, never green. { code (0, 1 or 2); state; text }.
    param([int]$ProcessExit, [string[]]$Lines)
    $non = @(@($Lines) | Where-Object { "" + $_ -ne "" -and ("" + $_).Trim() -ne "" })
    $last = ""; if ($non.Count -gt 0) { $last = ("" + $non[$non.Count - 1]).Trim() }
    $text = ""
    if ($last -ne "") { $text = $last; if ($text.Length -gt 700) { $text = $text.Substring(0, 700) } }
    if ($ProcessExit -ne 0 -and $ProcessExit -ne 1) { return [pscustomobject]@{ code = 2; state = "could not run"; text = ("process exit " + $ProcessExit + " (a horde without the verb answers 2)") } }
    $o = $null
    if ($last -ne "") { try { $o = ConvertFrom-HordeJson $last } catch { $o = $null } }
    if ($null -eq $o -or $o -isnot [pscustomobject] -or -not $o.PSObject.Properties["exit"]) { return [pscustomobject]@{ code = 2; state = "could not run"; text = "no -Json last line to read" } }
    # A WALK THAT STOPPED AT ITS BUDGET (T-0347 round 3) is said FIRST, from the parsed field, never from the cut line: the stop note sits deep in
    # repos[].reds[].note, and with two reds or a long report path the 700 characters kept below end before it, so the notice read as a plain
    # STILL RED on a merge that may no longer be the cause. The field is a count near the front of the line (cli/Merge.ps1, $finish).
    $stopLine = Get-HordeNightlyGuardsStopLine -Lines @($last)
    if ($stopLine -ne "") { $text = ($stopLine + "; " + $text) }
    $e = $o.exit
    if ($e -isnot [int] -and $e -isnot [long]) { return [pscustomobject]@{ code = 2; state = "could not run"; text = ("the -Json exit field is not a number: " + $text) } }
    if ($e -eq 0) {
        # NOTHING OWED (T-0562): the -Json line has a repos list and it is empty. A line with no repos field (older shapes) stays plain green. The
        # guards are per MERGE, not per tip: this answer names no sha, so what "nothing owed" is worth is judged against the checked record (core
        # Get-HordeNightlyCommitStatus), not here.
        $nothing = $false
        if ($o.PSObject.Properties["repos"] -and @($o.repos).Count -eq 0) { $nothing = $true }
        return [pscustomobject]@{ code = 0; state = $(if ($nothing) { "nothing owed" } else { "green" }); text = $text }
    }
    if ($e -eq 1) { return [pscustomobject]@{ code = 1; state = "RED"; text = $text } }
    if ($e -eq 2) { return [pscustomobject]@{ code = 2; state = "could not run"; text = $text } }
    return [pscustomobject]@{ code = 2; state = "could not run"; text = ("the -Json exit field is " + $e + ": " + $text) }
}

function Get-HordeNightlyVerdict {
    # What a slot run's exit means for a suite: green 0, skip 3 (the suite skipped itself), absent 126 (the suite is not in
    # this commit), UNRUN when the gate never had the slot, the memory or the night (125, 127, 128, 71), or the run was
    # cut off by STOP or by the night's own limit (timedOut); red anything else.
    # GATE EXIT 124, the suite ran past its limit: inside a bisect it is UNRUN, so a slow box never blames a merge
    # (T-0331 N2). At the TIP (-AtTip) it is HUNG, a finding reported as such: as unrun it held the tip back every night
    # a suite hangs, so the merge range grew without end and the hang was never reported (review of PR 380, finding 3).
    # A run with NO exit code is red: [int]$null is 0, which read it as green (review of PR 380, finding 5).
    param($Run, [switch]$AtTip)
    if ($Run.timedOut) { return "unrun" }
    if ($null -eq $Run.code -or "" + $Run.code -eq "") { return "red" }
    $c = [int]$Run.code
    if ($c -eq 0) { return "green" }
    if ($c -eq 3) { return "skip" }
    if ($c -eq 126) { return "absent" }
    if ($c -eq 124) { if ($AtTip) { return "hung" } return "unrun" }
    if ($c -eq 125 -or $c -eq 127 -or $c -eq 128 -or $c -eq 71) { return "unrun" }
    return "red"
}

function Test-HordeNightlySlotLost {
    # Did the gate run NOTHING: 125 (the slot or the memory was not had in the wait) or 128 (not idle and not night)?
    # Such a unit goes back on the end of the night's queue once (T-0491): on 2026-11-16 a review batch held the slot
    # from 21:56, Universal pytest-all gave up at 22:16 and was never tried again, so 14 merges got no pytest at all.
    # A run that timed out, or any other exit (124 past its limit, 127 the gate's own error, 71), did run or may have:
    # it is never retried.
    param($Run)
    if ($null -eq $Run -or $Run.timedOut) { return $false }
    if ($null -eq $Run.code -or "" + $Run.code -eq "") { return $false }
    $c = [int]$Run.code
    return ($c -eq 125 -or $c -eq 128)
}

function Get-HordeNightlyStoredVerdict {
    # The verdict to keep in state.json for a unit: -Verdict is tonight's, -Previous is what is stored ("" for none).
    # green, red and hung replace; anything else (unrun, absent) changes nothing. Returns "" for no change.
    # A SKIP carries a stored RED forward (a skip says nothing, so it must not clear a red, T-0331 N3) but NEVER a
    # stored green: the tip moves on over a skip, so a green kept across it would make the next red "newly red" and
    # bisect only the latest day's merges, naming an innocent one when the break came in a skipped day (review of
    # PR 380, finding 1). Stored "skip" is no verdict, so that red is reported with no merge named. A unit SKIPPED for a
    # need the night lacks is kept exactly as a skip: it says nothing about the code either.
    param([string]$Verdict, [string]$Previous = "")
    if ($Verdict -ceq "green" -or $Verdict -ceq "red" -or $Verdict -ceq "hung") { return $Verdict }
    if ($Verdict -ceq "skip" -or $Verdict -ceq "skipped") { if ($Previous -ceq "red") { return "" } return "skip" }
    return ""
}

function Get-HordeNightlyFileStem {
    # A run file's name (before .log, .gate, .args.json, .nodes) from a unit's tag. Night 2026-11-23 the net FAILED at
    # 05:43 writing a bisect .nodes file named after a whole pytest node id: 281 characters of path, over MAX_PATH, and
    # no report was written. A tag that fits keeps its readable name; a longer one keeps its first part (repo, bisect
    # commit, unit kind) and ends in a short hash of the whole tag, so two long ids never share a file. The full id
    # stays where it is read from: inside the .nodes file and in the log line.
    param([string]$Tag, [int]$MaxLength = 80)
    $safe = ($Tag -replace '[^A-Za-z0-9._-]', '_')
    if ($safe.Length -le $MaxLength) { return $safe }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hex = -join @($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Tag)) | ForEach-Object { $_.ToString("x2") }) } finally { $sha.Dispose() }
    return ($safe.Substring(0, $MaxLength - 13) + "-" + $hex.Substring(0, 12))
}

function Format-HordeNightlyArgument {
    # One argument for a Windows command line (CommandLineToArgvW rules): bare when it holds no space or double quote,
    # otherwise quoted, with backslashes before a quote and at the end doubled.
    param([string]$Arg)
    if ($Arg -eq "") { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    $q = [regex]::Replace($Arg, '(\\*)"', { param($m) $m.Groups[1].Value + $m.Groups[1].Value + '\"' })
    $q = [regex]::Replace($q, '(\\+)$', { param($m) $m.Groups[1].Value + $m.Groups[1].Value })
    return ('"' + $q + '"')
}

function Invoke-HordeNightlyProcess {
    # Run a program with a TIME LIMIT (review of PR 380, finding 4: clone, fetch and the tell had none, and a wedged
    # one kept the night's lock, so every following night exited at the lock). A hidden child, its output and error
    # collected from files; past -TimeoutSeconds the child and the tree under it are ended BY ITS PID, never by name.
    # A .ps1 is run by this shell's own executable. { code ($null when it timed out or none was read); timedOut; lines }.
    param([string]$FilePath, [string[]]$ArgumentList = @(), [int]$TimeoutSeconds = 300)
    $argv = @($ArgumentList)
    if ($FilePath -like "*.ps1") { $argv = @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", $FilePath) + $argv; $FilePath = (Get-Process -Id $PID).Path }
    $base = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-nightly-proc-" + [guid]::NewGuid().ToString("N"))
    $outF = $base + ".out"; $errF = $base + ".err"
    $line = (@($argv | ForEach-Object { Format-HordeNightlyArgument ("" + $_) })) -join " "
    $sp = @{ FilePath = $FilePath; PassThru = $true; WindowStyle = "Hidden"; RedirectStandardOutput = $outF; RedirectStandardError = $errF }
    if ($line -ne "") { $sp["ArgumentList"] = $line }
    $code = $null; $timedOut = $false; $lines = @()
    try {
        $p = Start-Process @sp
        $null = $p.Handle
        if (-not $p.WaitForExit([math]::Max(1, $TimeoutSeconds) * 1000)) {
            $timedOut = $true
            & taskkill.exe /PID $p.Id /T /F | Out-Null
            [void]$p.WaitForExit(10000)
        } else { $p.WaitForExit(); $code = $p.ExitCode }
        foreach ($f in @($outF, $errF)) { if (Test-Path -LiteralPath $f) { $lines += @(Get-Content -LiteralPath $f | ForEach-Object { "" + $_ }) } }
    } finally { Remove-Item -LiteralPath $outF, $errF -Force -ErrorAction SilentlyContinue }
    return [pscustomobject]@{ code = $code; timedOut = $timedOut; lines = @($lines) }
}

function Get-HordeNightlyTellOutcome {
    # What the tell program's exit means: "told", "unconfirmed" or "retry" (review of PR 380, finding 2). Its exit codes:
    # 0 delivered and 6 posted to the target's mailbox, handed over at its next turn end ("delayed, NOT lost ... DO NOT
    # RESEND"): both are TOLD. 2 the text left the box, unconfirmed: a resend could double it, so it is not retried, and
    # the findings stay pending for the next report. Anything else (1 not typed, 3 the box held other text, 4 the
    # reader failed, 5 a fragment, no exit code at all) is worth another try.
    param($Code)
    if ($null -eq $Code) { return "retry" }
    $c = [int]$Code
    if ($c -eq 0 -or $c -eq 6) { return "told" }
    if ($c -eq 2) { return "unconfirmed" }
    return "retry"
}

function Invoke-HordeNightlyTell {
    # Tell the target the report in -File: 0 told, 3 not told (no program, a throw, an exit that is not told after
    # -Tries tries, -RetrySeconds apart). Returns exactly one int: the program's output is collected, never left loose
    # (left loose it would join the return value, T-0331 N1), and each line of it goes to -Say, so the log keeps the
    # program's reason and mail id (review of PR 380, finding 7). -Say is a scriptblock taking one line.
    # Each try is time-boxed (-TimeoutSeconds, Invoke-HordeNightlyProcess): a tell that hangs is a failed try.
    param([string]$Program, [string]$Target, [string]$File, [string]$ReportPath = "", [scriptblock]$Say = { param($l) }, [switch]$NoTell, [int]$Tries = 3, [int]$RetrySeconds = 120, [int]$TimeoutSeconds = 300)
    if ($ReportPath -eq "") { $ReportPath = $File }
    if ($NoTell) { return 0 }
    $cmd = Get-Command $Program -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $cmd) { & $Say ("the tell program '" + $Program + "' is not on the PATH, the report is at " + $ReportPath); return 3 }
    for ($try = 1; $try -le [math]::Max(1, $Tries); $try++) {
        $code = $null
        try {
            $run = Invoke-HordeNightlyProcess -FilePath $cmd.Source -ArgumentList @("tell", $Target, "-Kind", "report", "-MessageFile", $File) -TimeoutSeconds $TimeoutSeconds
            $code = $run.code
            foreach ($l in @($run.lines)) { $t = ConvertTo-HordeNightlyText ("" + $l); if ($t -ne "") { & $Say ("tell: " + $t) } }
            if ($run.timedOut) { & $Say ("the tell to " + $Target + " ran past " + $TimeoutSeconds + " s and was ended") }
        } catch { & $Say ("the tell to " + $Target + " threw: " + $_.Exception.Message) }
        $what = Get-HordeNightlyTellOutcome $code
        if ($what -ceq "told") { & $Say ("report sent to " + $Target + " (exit " + $code + ")"); return 0 }
        if ($what -ceq "unconfirmed") { & $Say ("the tell to " + $Target + " is unconfirmed (exit 2), not resent: the report is at " + $ReportPath); return 3 }
        & $Say ("the tell to " + $Target + " failed with exit " + $code + " (try " + $try + " of " + $Tries + "), the report is at " + $ReportPath)
        if ($try -lt $Tries -and $RetrySeconds -gt 0) { Start-Sleep -Seconds $RetrySeconds }
    }
    return 3
}

function Get-HordeNightlyFindingLines {
    # The findings of one repo row, one line each and not indented: every bisected unit's line (named merge, flaky,
    # capped, inconclusive) and the red units with no verdict last night. The report prints them, and a night whose
    # tell failed keeps them pending for the next report.
    param($Row)
    $lines = @()
    foreach ($k in @($Row.culprits)) {
        if ($k.state -ceq "found") { $lines += ("RED " + $k.unit + " first red at merge " + (Format-HordeNightlyMerge -Merge $k.merge) + " (" + $k.runs + " runs)") }
        elseif ($k.state -ceq "flaky") { $lines += ("RED " + $k.unit + " was not red when run again at the tip: flaky, no merge named") }
        elseif ($k.state -ceq "base-red") { $lines += ("RED " + $k.unit + " was red at last night's tip " + (Format-HordeNightlySha $k.between[0]) + " too: not the day's merges (the box or a need changed?), no merge named") }
        elseif ($k.state -ceq "capped") { $lines += ("RED " + $k.unit + " not bisected to one merge (run cap): after " + $(if ("" + $k.between[0] -eq "") { "last night" } else { (Format-HordeNightlySha $k.between[0]) }) + " up to " + (Format-HordeNightlySha $k.between[1])) }
        elseif ($k.state -ceq "none") { $lines += ("RED " + $k.unit + " has no merge since last night to name") }
        else { $lines += ("RED " + $k.unit + " bisect inconclusive (a run did not happen): " + $k.state) }
    }
    $c = $Row.compare
    if ($c.PSObject.Properties["hung"]) { foreach ($u in @($c.hung)) { $lines += ("HUNG " + $u + " ran past its time limit at the tip: no merge named (a bisect cannot tell a slow box from a hang)") } }
    foreach ($u in @($c.newRed | Select-Object -First 15)) { $lines += ("red, no verdict last night: " + $u) }
    if (@($c.newRed).Count -gt 15) { $lines += ("red, no verdict last night: and " + (@($c.newRed).Count - 15) + " more") }
    return @($lines | ForEach-Object { ConvertTo-HordeNightlyText $_ })
}

function Update-HordeNightlyState {
    # The state.json to keep after a night, as data: @{ lastTip; units; pending }. -State is last night's (the same
    # shape; pending may be missing). TEST STATE AND TOLD STATE ARE SEPARATE (review of PR 380, finding 2): tonight's
    # verdicts are kept whether or not M was told, so a red is never re-labelled newly red night after night and
    # re-bisected; what M has not been told is kept apart, in pending: when -Told is false, tonight's -Findings join it
    # (each prefixed with -Date), and the next report re-lists all of it until a tell succeeds, which empties it.
    # The verdicts of the units that ran replace last night's (Get-HordeNightlyStoredVerdict); for a pytest repo whose
    # whole run finished, a stored red node that is not red tonight is gone. The tip moves only when -Complete (every
    # unit ran), so a short night widens tomorrow's range instead of losing a merge.
    param($State, $Verdicts, [string]$Kind = "horde", [string]$Tip = "", [bool]$Complete = $false, [bool]$Told = $false, [string[]]$Findings = @(), [string]$Date = "", [int]$MaxPending = 40, $AcceptedReds = $null)
    $units = @{}
    foreach ($k in @($State.units.Keys)) { $units[$k] = $State.units[$k] }
    foreach ($k in @($Verdicts.Keys)) {
        $prev = ""; if ($units.ContainsKey($k)) { $prev = "" + $units[$k] }
        $keep = Get-HordeNightlyStoredVerdict -Verdict ("" + $Verdicts[$k]) -Previous $prev
        if ($keep -ne "") { $units[$k] = $keep }
    }
    if ($Kind -ceq "pytest" -and $Verdicts.ContainsKey("pytest-all")) {
        foreach ($k in @($units.Keys)) { if ($k -like "pytest-node|*" -and -not $Verdicts.ContainsKey($k)) { $units.Remove($k) } }
    }
    $last = "" + $State.lastTip
    if ($Complete) { $last = $Tip }
    $pending = @()
    if ($State.ContainsKey("pending")) { $pending = @($State.pending | Where-Object { "" + $_ -ne "" } | ForEach-Object { "" + $_ }) }
    if ($Told) { $pending = @() }
    else { foreach ($f in @($Findings)) { if ("" + $f -ne "") { $pending += (ConvertTo-HordeNightlyText ($Date + ": " + $f)) } } }
    if ($pending.Count -gt $MaxPending) { $pending = @($pending[($pending.Count - $MaxPending)..($pending.Count - 1)]) }
    # THE ACCEPTED REDS (T-0562): -AcceptedReds is the set in force tonight (Get-HordeNightlyAcceptance; the state's own when not given). What is kept is
    # that set met with the units still red in the state to be saved, so a unit that went green (or left the run) is out and never returns on its own. A
    # unit that did not run or only skipped keeps its stored red and so its place. NOTHING is added here: only the seed and Add-HordeNightlyAcceptedRed add.
    $src = $AcceptedReds
    if ($null -eq $src -and $State.ContainsKey("acceptedReds")) { $src = $State.acceptedReds }
    $accNext = @{}
    if ($src -is [System.Collections.IDictionary]) { foreach ($k in @($src.Keys)) { if ($units.ContainsKey($k) -and ("" + $units[$k]) -ceq "red") { $accNext[$k] = $src[$k] } } }
    return @{ lastTip = $last; units = $units; pending = @($pending); acceptedReds = $accNext }
}

function Get-HordeNightlyCoverageFindings {
    # THE COVERAGE FLOOR (2026-11-06). On the night of 2026-11-05 YedPool/horde ran 10 of 476 units and no guards, and the
    # net exited 0. The reports of 2026-10-23 to 11-05 read 5, 0, 0, 99.8, 56.8, 88, 100, 100, 100 and 2.1 percent. The list
    # of findings, "" free: a repo whose run share is under -FloorPercent, or that has no unit that ran at all, and a repo
    # whose guards could not run. Skipped units are outside the count, as they are outside the run count. -FloorPercent 0: none.
    param([object[]]$Repos, [int]$FloorPercent = 0)
    $out = @()
    if ($FloorPercent -le 0) { return $out }
    foreach ($r in @($Repos)) {
        $ran = [int]$r.suiteCount; $all = $ran + [int]$r.unrunCount
        $pct = $(if ($all -gt 0) { [int][math]::Floor(100.0 * $ran / $all) } else { 0 })
        if ($ran -le 0 -or $pct -lt $FloorPercent) { $out += ("" + $r.repo + " ran " + $ran + " of " + $all + " units (" + $pct + " percent)") }
        $gs = "" + $r.guards.state
        if ($gs -cne "green" -and $gs -cne "RED" -and $gs -cne "nothing owed" -and $gs -notlike "no repo-wide guard*") { $out += ("" + $r.repo + " ran no guards") }
    }
    return $out
}

function Get-HordeNightlyHeadlineStatus {
    # COMPLETE, or INCOMPLETE with why: units not run, an incomplete repo, guards that did not run (T-0331 N4/N5), a
    # bisect that named no merge. Under the coverage floor it first says so, in the words the watcher reads as a miss.
    param([object[]]$Repos, [int]$CoverageFloorPercent = 0)
    $why = @()
    $unrun = 0; $inc = @(); $gbad = @(); $gred = @(); $hung = 0; $unnamed = 0
    foreach ($r in @($Repos)) {
        if ($r.PSObject.Properties["culprits"]) { $unnamed += @(@($r.culprits) | Where-Object { @("capped", "inconclusive", "flaky") -ccontains ("" + $_.state) }).Count }
        $unrun += [int]$r.unrunCount
        if ($r.compare.PSObject.Properties["hung"]) { $hung += @($r.compare.hung).Count }
        if ("" + $r.incomplete -ne "") { $inc += $r.repo }
        $gs = "" + $r.guards.state
        if ($gs -ceq "RED") { $gred += $r.repo }
        elseif ($gs -ceq "nothing owed") {
            # Guards owed nothing: rightly so only when the range is known and every merge in it is in the checked record (T-0562).
            $lt = "" + (Get-HordeNightlyRowField $r "lastTip" "")
            $un = Get-HordeNightlyRowField $r "uncheckedMerges" $null
            if ($lt -eq "" -or $null -eq $un -or [int]$un -ne 0) { $gbad += $r.repo }
        }
        elseif ($gs -cne "green" -and $gs -notlike "no repo-wide guard*") { $gbad += $r.repo }
    }
    if ($inc.Count -gt 0) { $why += ("the night did not finish in " + ($inc -join ", ")) }
    if ($unrun -gt 0) { $why += ("" + $unrun + " units not run") }
    if ($gbad.Count -gt 0) { $why += ("guards could not run or did not run in " + ($gbad -join ", ")) }
    # A newly red unit whose bisect named no merge (capped, inconclusive or flaky) is not a finished answer: COMPLETE
    # read as every new red has a name (review of PR 380, finding 11).
    if ($unnamed -gt 0) { $why += ("" + $unnamed + " bisects named no merge (capped, inconclusive or flaky)") }
    $thin = @(Get-HordeNightlyCoverageFindings -Repos $Repos -FloorPercent $CoverageFloorPercent)
    # A night below the floor is never COMPLETE: a repo with no units has no other reason to say so, and readers trust the word.
    if ($thin.Count -gt 0 -and $why.Count -eq 0) { $why += "nothing ran" }
    $t = $(if ($why.Count -gt 0) { "INCOMPLETE: " + ($why -join ", ") + "." } else { "COMPLETE." })
    if ($thin.Count -gt 0) { $t = "BELOW THE COVERAGE FLOOR of " + $CoverageFloorPercent + " percent: " + ($thin -join ", ") + ". " + $t }
    if ($gred.Count -gt 0) { $t += " GUARDS RED in " + ($gred -join ", ") + "." }
    if ($hung -gt 0) { $t += " HUNG: " + $hung + " units ran past their time limit." }
    # Skipped units are not INCOMPLETE (the night lacks the same thing every night, so it would never read COMPLETE), but
    # the headline says how many, so a night that skipped half the suite never reads as a whole one.
    $skipped = 0
    foreach ($r in @($Repos)) { if ($r.compare.PSObject.Properties["skipped"]) { $skipped += @($r.compare.skipped).Count } }
    if ($skipped -gt 0) { $t += " SKIPPED: " + $skipped + " units, the night lacks what they need (never green)." }
    return $t
}

function Format-HordeNightlySha {
    # The first 8 characters of a sha, or all of a shorter one.
    param($Sha)
    $s = "" + $Sha
    return $s.Substring(0, [math]::Min(8, $s.Length))
}

function Format-HordeNightlyMerge {
    # "<short sha> PR 123 T-0331 by lane: subject", as far as it is known. Sanitized by the caller's line.
    param($Merge)
    $s = Format-HordeNightlySha $Merge.sha
    $bits = @($s)
    if ("" + $Merge.pr -ne "") { $bits += ("PR " + $Merge.pr) }
    if ("" + $Merge.task -ne "") { $bits += ("" + $Merge.task) }
    if ("" + $Merge.by -ne "") { $bits += ("by " + $Merge.by) }
    $line = $bits -join " "
    if ("" + $Merge.subject -ne "") { $line += ": " + $Merge.subject }
    return $line
}

function New-HordeNightlyReport {
    # The body of the tell to M, one repo or many: -Repos is a list of
    #   { repo; tip; lastTip; merges (list); guards = { state; text }; suiteCount; unrunCount; compare; culprits; notes; incomplete;
    #     pending (optional: findings of earlier nights whose tell failed) }
    # where culprits is a list of { unit; state; sha; merge; runs; between }. Returns the text, every line sanitized.
    # -Memory (optional): { giveUps; minFreeGB; minCommitGB; holders = [{ name; count; gb }] } - when a gate gave up
    # waiting for memory, one line says how often and names the top 3 holders of the last give-up.
    # -AppLines (optional): the lines of the night's app closer (tools/nightly/AppCloser.ps1), CLOSED first.
    # -StatusLines (optional): what the night did about its postmerge-net commit statuses (Publish-HordeNightlyCommitStatuses), T-0562.
    # -MeterLines (optional): the stale fleet meter alarm (Get-HordeNightlyMeterLines), T-0588.
    # -SpawnLines (optional): the night's spawn timing line (Get-HordeNightlySpawnTiming), T-0611.
    param([string]$Date, [object[]]$Repos, $Memory = $null, [string[]]$AppLines = @(), [int]$CoverageFloorPercent = 0, [string[]]$StatusLines = @(), [string[]]$MeterLines = @(), [string[]]$SpawnLines = @())
    $lines = @()
    $newly = 0; foreach ($r in @($Repos)) { $newly += @($r.compare.newlyRed).Count }
    $lines += ("Nightly net " + $Date + ": " + $newly + " newly red across " + @($Repos).Count + " repos. " + (Get-HordeNightlyHeadlineStatus -Repos $Repos -CoverageFloorPercent $CoverageFloorPercent))
    foreach ($a in @($AppLines)) { if ("" + $a -ne "") { $lines += ("" + $a) } }
    foreach ($a in @($StatusLines)) { if ("" + $a -ne "") { $lines += ("" + $a) } }
    foreach ($a in @($MeterLines)) { if ("" + $a -ne "") { $lines += ("" + $a) } }
    foreach ($a in @($SpawnLines)) { if ("" + $a -ne "") { $lines += ("" + $a) } }
    if ($null -ne $Memory -and [int]$Memory.giveUps -gt 0) {
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $who = @(@($Memory.holders) | Select-Object -First 3 | ForEach-Object { $_.name + " " + $_.count + " processes " + ([double]$_.gb).ToString("0.0", $inv) + " GB" })
        $lines += ("MEMORY: " + $Memory.giveUps + " slot waits gave up on memory (floor " + $Memory.minFreeGB + " GB free, " + $Memory.minCommitGB + " GB commit headroom). Held by: " + $(if ($who.Count -gt 0) { $who -join ", " } else { "not listed" }) + ".")
    }
    foreach ($r in @($Repos)) {
        $lines += ""
        $tipShort = Format-HordeNightlySha $r.tip
        $lastShort = $(if ("" + $r.lastTip -eq "") { "none (first run)" } else { (Format-HordeNightlySha $r.lastTip) })
        $lines += ("REPO " + $r.repo + ": tip " + $tipShort + ", last night " + $lastShort + ", " + @($r.merges).Count + " merges in between.")
        if ($r.incomplete) { $lines += ("  INCOMPLETE: " + $r.incomplete) }
        $lines += ("  guards: " + $r.guards.state + $(if ("" + $r.guards.text -ne "") { " - " + $r.guards.text } else { "" }))
        $lines += ("  units run: " + $r.suiteCount + ", not run (slot, memory or night ran out): " + $r.unrunCount)
        $c = $r.compare
        # SKIPPED units, one line per reason (the same need skips the same suite in both shells): -Repos rows may carry
        # skipReasons, unit -> why; a unit compared as skipped with no reason given is still listed.
        $sk = @(); if ($c.PSObject.Properties["skipped"]) { $sk = @($c.skipped) }
        if ($sk.Count -gt 0) {
            $why = @{}; if ($r.PSObject.Properties["skipReasons"] -and $null -ne $r.skipReasons) { $why = $r.skipReasons }
            $lines += ("  skipped (the night lacks what they need, not run, never green): " + $sk.Count)
            $groups = [ordered]@{}
            foreach ($u in $sk) {
                $w = $(if ($why.ContainsKey($u) -and "" + $why[$u] -ne "") { "" + $why[$u] } else { "no reason recorded" })
                if (-not $groups.Contains($w)) { $groups[$w] = @() }
                $groups[$w] += $u
            }
            foreach ($w in @($groups.Keys)) { $lines += ("  SKIPPED " + (@($groups[$w]) -join ", ") + " - " + $w) }
        }
        $lines += ("  newly red (green last night): " + @($c.newlyRed).Count + ", still red: " + @($c.stillRed).Count + ", red with no verdict last night: " + @($c.newRed).Count + ", fixed: " + @($c.fixed).Count)
        foreach ($f in @(Get-HordeNightlyFindingLines -Row $r)) { $lines += ("  " + $f) }
        foreach ($u in @($c.stillRed | Select-Object -First 15)) { $lines += ("  still red: " + $u) }
        if (@($c.stillRed).Count -gt 15) { $lines += ("  still red: and " + (@($c.stillRed).Count - 15) + " more") }
        if ($true -eq (Get-HordeNightlyRowField $r "acceptedDropped" $false)) {
            $lines += ("  ACCEPTED REDS: the accepted-reds set is missing (seeded on " + (Get-HordeNightlyRowField $r "seededAt" "an unknown date") + "): treated as EMPTY and never seeded again, so every still-red unit counts against the status until it is accepted by hand")
        }
        if ($r.PSObject.Properties["acceptedReds"] -and $r.acceptedReds -is [System.Collections.IDictionary]) {
            $shown = 0
            foreach ($u in @($c.stillRed)) {
                if (-not $r.acceptedReds.ContainsKey("" + $u)) { continue }
                if ($shown -ge 15) { break }
                $ar = $r.acceptedReds["" + $u]
                $lines += ("  accepted red: " + $u + " - " + $(if ("" + $ar.task -ne "") { "owned by " + $ar.task } else { "no owning task (" + $ar.reason + ")" }) + ", accepted by " + $ar.by + " on " + $ar.at)
                $shown++
            }
        }
        if ($r.PSObject.Properties["pending"]) { foreach ($p in @($r.pending)) { if ("" + $p -ne "") { $lines += ("  NOT TOLD BEFORE (that night's tell failed): " + $p) } } }
        foreach ($n in @($r.notes)) { $lines += ("  note: " + $n) }
    }
    return ((@($lines | ForEach-Object { ConvertTo-HordeNightlyText $_ })) -join "`n")
}

function Read-HordeNightlyMeterStatus {
    # The fleet meter's own answer about its data: `node fleet-metrics/cli.mjs status --json` (it never makes the
    # database, and a home with none answers {"exists":false}). Time-boxed like every child of the night.
    # { ok; text; detail }: ok is false when node is missing, the program is missing, it timed out or exited non-zero.
    param([string]$CliPath, [string]$HordeHome, [int]$TimeoutSeconds = 60)
    $node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $node) { return [pscustomobject]@{ ok = $false; text = ""; detail = "node is not on the PATH" } }
    if (-not (Test-Path -LiteralPath $CliPath)) { return [pscustomobject]@{ ok = $false; text = ""; detail = "the meter program is not at " + $CliPath } }
    $before = $env:HORDE_HOME
    $env:HORDE_HOME = $HordeHome
    try { $run = Invoke-HordeNightlyProcess -FilePath $node.Source -ArgumentList @($CliPath, "status", "--json") -TimeoutSeconds $TimeoutSeconds }
    finally { $env:HORDE_HOME = $before }
    if ($run.timedOut) { return [pscustomobject]@{ ok = $false; text = ""; detail = "it ran past " + $TimeoutSeconds + " s" } }
    # Invoke-HordeNightlyProcess joins stdout AND stderr: node may print a warning beside the answer (T-0588 review), so the
    # answer is the last line that is a JSON object. With none, the whole text stays and the report says it was not understood.
    $text = (@($run.lines) -join "`n").Trim()
    $obj = @($run.lines | Where-Object { ("" + $_).Trim() -clike "{*" })
    if ($run.code -eq 0 -and $obj.Count -gt 0) { $text = ("" + $obj[$obj.Count - 1]).Trim() }
    if ($run.code -ne 0) { return [pscustomobject]@{ ok = $false; text = ""; detail = "exit " + $run.code + ": " + $text } }
    return [pscustomobject]@{ ok = $true; text = $text; detail = "" }
}

function Get-HordeNightlyMeterLines {
    # T-0588: THE STALE-METER ALARM. On 2026-10-21 the meter's two scheduled tasks were lost in the home move and its
    # newest row stayed at that date for seven weeks, with nothing saying so. The night runs from its own task, so it is
    # the check that does not depend on the meter's schedule. Pure: -Read is Read-HordeNightlyMeterStatus's answer, -NowMs
    # the clock. Returns the lines for the report head, "" free:
    #   no meter database at all, or one that never held a row: nothing (the meter was never set up on this box);
    #   a last collect run (else, with no heartbeat yet, the newest row) older than -StaleHours: one line naming the meter, its age and the likely cause and fix;
    #   a status that could not be read: one line saying so (a check that fails quietly is the incident again).
    # 2 hours: the collect task runs every 15 minutes, so 2 h is eight missed runs, past any busy spell or a slow box, and
    # well under the nightly's own day. The nightly runs once a day, so one line per night is one alarm per episode.
    param($Read, [long]$NowMs, [double]$StaleHours = 2)
    if (-not $Read.ok) { return @(ConvertTo-HordeNightlyText ("FLEET METER: its data age could not be read (" + $Read.detail + "), so its scheduled tasks are unchecked")) }
    $st = $null
    try { $st = ConvertFrom-HordeJson ("" + $Read.text) } catch { $st = $null }
    if ($null -eq $st -or $null -eq $st.PSObject.Properties["exists"]) { return @("FLEET METER: its data age could not be read (the status answer was not understood), so its scheduled tasks are unchecked") }
    if (-not [bool]$st.exists) { return @() }
    # LIVENESS, NOT ACTIVITY (T-0588): the night reads the meter at about 06:00 to 06:30, the fleet's quietest hours, so the age of the
    # newest row would often mean "the fleet was idle". Every collect run writes a heartbeat (lastCollectAt), found anything or not, and
    # that is what is aged. An old database with no heartbeat yet falls back to its newest collect row; with neither: nothing is said.
    $beat = 0L
    if ($null -ne $st.PSObject.Properties["lastCollectAt"] -and $null -ne $st.lastCollectAt) { $beat = [long]$st.lastCollectAt }
    $newest = 0L
    if ($null -ne $st.PSObject.Properties["newest"] -and $null -ne $st.newest) { $newest = [long]$st.newest }
    $what = "its last collect run"
    $stamp = $beat
    if ($stamp -le 0) { $what = "its newest row"; $stamp = $newest }
    if ($stamp -le 0) { return @() }
    $ageMs = $NowMs - $stamp
    if ($ageMs -le [long]($StaleHours * 3600000)) { return @() }
    $h = $ageMs / 3600000.0
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $age = $(if ($h -lt 48) { $h.ToString("0.0", $inv) + " h" } else { [math]::Round($h / 24.0).ToString($inv) + " days" })
    $on = [DateTimeOffset]::FromUnixTimeMilliseconds($stamp).ToString("yyyy-MM-dd")
    return @(ConvertTo-HordeNightlyText ("FLEET METER: " + $what + " is " + $age + " old (from " + $on + "), so the meter has stopped collecting; its scheduled tasks may be missing: run fleet-metrics/register-schedule.ps1"))
}

# ---------------------------------------------------------------- T-0611: spawn timing
# THE NIGHT'S START-UP CLOCK. Starting a shell got slow on this box (build 26300.10251: powershell about 261 ms bare, pwsh about 352,
# horde help about 1144 and 1241), and nothing recorded when it changed. Once a night, before the units, the net times 20 bare
# spawns (<shell> -NoProfile -Command exit) and 5 horde help spawns per shell and writes ONE line: median and p90 per shell and kind,
# and the Windows build as CurrentBuild.UBR. It is a measurement, never a gate: it cannot fail or delay the night beyond its own
# few seconds (core Get-HordeNightlySpawnTiming never throws).

function Get-HordeSpawnStat {
    # Median and p90 in whole milliseconds of a list of times. Median of an even count is the mean of the middle two; p90 is the
    # nearest rank (the ceiling of 0.9 times the count, 1-based). Half a millisecond rounds up.
    param([double[]]$Ms)
    $v = @($Ms | Sort-Object)
    if ($v.Count -eq 0) { throw "no samples" }
    $mid = $(if ($v.Count % 2 -eq 1) { $v[($v.Count - 1) / 2] } else { ($v[$v.Count / 2 - 1] + $v[$v.Count / 2]) / 2.0 })
    $rank = [int][math]::Ceiling([math]::Round(0.9 * $v.Count, 9))
    $round = [System.MidpointRounding]::AwayFromZero
    return [pscustomobject]@{ median = [int][math]::Round($mid, 0, $round); p90 = [int][math]::Round($v[$rank - 1], 0, $round); count = $v.Count }
}

function Get-HordeWindowsBuild {
    # CurrentBuild.UBR from HKLM (read only). A missing or non-numeric UBR gives the build alone (26300), an unreadable build "unknown".
    # -Reader is for the suite: returns an object with CurrentBuild and UBR.
    param([scriptblock]$Reader = { Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction Stop })
    try {
        $k = & $Reader
        $b = $(if ($null -ne $k.PSObject.Properties["CurrentBuild"]) { ("" + $k.CurrentBuild).Trim() } else { "" })
        $u = $(if ($null -ne $k.PSObject.Properties["UBR"]) { ("" + $k.UBR).Trim() } else { "" })
        if ($b -notmatch '^\d+$') { return "unknown" }
        if ($u -notmatch '^\d+$') { return $b }
        return ($b + "." + $u)
    } catch { return "unknown" }
}

function Invoke-HordeSpawnOnce {
    # The real spawner: starts <Exe> <ArgList> with output captured (so nothing shows and a full pipe cannot block it) and returns the
    # milliseconds from before the start to the exit. A non-zero exit or one that outlasts -TimeoutSeconds is an error: a timing of
    # a start-up that failed says nothing.
    param([string]$Exe, [string[]]$ArgList, [int]$TimeoutSeconds = 15)
    $q = @($ArgList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ($q -join " ")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill() } catch { }; throw ("spawn of " + (Split-Path -Leaf $Exe) + " ran past " + $TimeoutSeconds + " s") }
        $sw.Stop()
        if ($p.ExitCode -ne 0) { throw ("spawn of " + (Split-Path -Leaf $Exe) + " exited " + $p.ExitCode) }
        return [double]$sw.Elapsed.TotalMilliseconds
    } finally { $p.Dispose() }
}

function Get-HordeNightlySpawnTiming {
    # -Shells: list of @{ name; exe }. A shell whose exe is not a file is MISSING (said so, never an error). -HordeScript: horde.ps1, for the
    # help spawns. -Spawner: { param($Exe, $ArgList) -> milliseconds }, the real one by default; the suite injects its own so no process starts.
    # THE BUDGET: -BudgetSeconds (30, M's limit for the whole timing) is checked before every spawn; once used, the timing stops, reports what
    # it has and the line ends "partial: budget N s reached". A spawn that fails (or outlasts the 15 s of Invoke-HordeSpawnOnce) stops only its
    # own shell and kind: the samples already taken are kept ("(2 of 20, stopped: exited 1)"), a kind with none says "not measured: <why>".
    # Returns { ok; line; rows } and NEVER THROWS: a failure outside any spawn is ok = false and one line saying so, because a timing must not
    # fail the night. ok is false also when nothing at all was measured.
    param([object[]]$Shells, [string]$HordeScript, [scriptblock]$Spawner = { param($Exe, $ArgList) Invoke-HordeSpawnOnce -Exe $Exe -ArgList $ArgList }, [scriptblock]$BuildReader = $null, [int]$BareCount = 20, [int]$HelpCount = 5, [int]$BudgetSeconds = 30)
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $build = $(if ($null -ne $BuildReader) { Get-HordeWindowsBuild -Reader $BuildReader } else { Get-HordeWindowsBuild })
        $rows = @()
        $parts = @()
        $partial = $false
        $measured = 0
        foreach ($sh in @($Shells)) {
            if ($partial) { break }
            if (-not (Test-Path -LiteralPath $sh.exe -PathType Leaf)) { $rows += [pscustomobject]@{ shell = $sh.name; kind = "all"; missing = $true; median = 0; p90 = 0; count = 0 }; $parts += ($sh.name + " MISSING"); continue }
            foreach ($kind in @("bare", "help")) {
                if ($partial) { break }
                $argList = $(if ($kind -ceq "bare") { @("-NoProfile", "-Command", "exit") } else { @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $HordeScript, "help") })
                $n = $(if ($kind -ceq "bare") { $BareCount } else { $HelpCount })
                $ms = New-Object System.Collections.Generic.List[double]
                $why = ""
                try {
                    for ($i = 0; $i -lt $n; $i++) {
                        if ($sw.Elapsed.TotalSeconds -ge $BudgetSeconds) { $partial = $true; break }
                        $ms.Add([double](& $Spawner $sh.exe $argList))
                    }
                } catch { $why = "" + $_.Exception.Message }
                if ($ms.Count -eq 0) {
                    $rows += [pscustomobject]@{ shell = $sh.name; kind = $kind; missing = $false; median = 0; p90 = 0; count = 0 }
                    if ($why -ne "") { $parts += ($sh.name + " " + $kind + " not measured: " + $why) }
                    continue
                }
                $measured++
                $st = Get-HordeSpawnStat -Ms $ms.ToArray()
                $rows += [pscustomobject]@{ shell = $sh.name; kind = $kind; missing = $false; median = $st.median; p90 = $st.p90; count = $st.count }
                $text = $sh.name + " " + $kind + " median " + $st.median + " ms p90 " + $st.p90 + " ms"
                if ($why -ne "") { $text += " (" + $st.count + " of " + $n + ", stopped: " + $why + ")" }
                elseif ($st.count -lt $n) { $text += " (" + $st.count + " of " + $n + ")" }
                $parts += $text
            }
        }
        if ($partial) { $parts += ("partial: budget " + $BudgetSeconds + " s reached") }
        $anyShell = @($rows | Where-Object { -not $_.missing }).Count -gt 0
        return [pscustomobject]@{ ok = ($measured -gt 0 -or -not $anyShell); line = (ConvertTo-HordeNightlyText ("SPAWN TIMING build " + $build + ": " + ($parts -join ", "))); rows = $rows }
    } catch {
        return [pscustomobject]@{ ok = $false; line = (ConvertTo-HordeNightlyText ("SPAWN TIMING not measured: " + $_.Exception.Message)); rows = @() }
    }
}

function Get-HordeNightlyMailPath {
    # T-0577: the mail copy of a report sits beside it, <date>.txt -> <date>.mail.txt. The report file itself is never cut.
    param([string]$ReportPath)
    if ($ReportPath -match '\.txt$') { return ($ReportPath.Substring(0, $ReportPath.Length - 4) + ".mail.txt") }
    return ($ReportPath + ".mail.txt")
}

function New-HordeNightlyMailBody {
    # T-0577: the report cut to -Limit characters for the tell (a wezfleet mail has a size limit), BY PRIORITY, never by position.
    # On 2026-12-03 a plain cut at 6000 fell inside the report file and took the whole horde section (3 newly red) with it,
    # because Universal's 26 still-red and 26 accepted-red lines came first. Pure: text in, text out, no IO.
    # The structure it keys on is New-HordeNightlyReport's: the lines before the first "REPO " line (summary, app and status lines,
    # memory) and each repo section ("REPO ..." to the next one). A section is PROTECTED when it has newly red units
    # ("newly red (green last night): N" with N above 0), an "INCOMPLETE:" line, or units not run ("not run ...: N" above 0).
    # Never cut: the head, every line of a protected section, every blank line. Cut in this order, only as far as needed:
    #   1. "accepted red:" lines, 2. "still red:" lines (both of unprotected sections), 3. "note:" lines of unprotected
    #   (the pending and the head lines are never touched), the last lines first. Each repo says how many it lost. The text always ends
    #   with the full report's path. When the kept lines alone pass -Limit they are kept anyway and the text says so.
    param([string]$Report, [int]$Limit = 6000, [string]$FullPath = "")
    $src = @("" + $Report -split "`n")
    $n = $src.Count
    $sec = New-Object 'int[]' $n          # section index per line, -1 = head
    $protected = @{}
    $cur = -1; $count = 0
    for ($i = 0; $i -lt $n; $i++) {
        if ($src[$i] -clike "REPO *") { $cur = $count; $count++; $protected[$cur] = $false }
        $sec[$i] = $cur
        if ($cur -ge 0) {
            $l = $src[$i]
            if ($l -like "INCOMPLETE:*") { $protected[$cur] = $true }
            elseif ($l -match '^newly red \(green last night\): (\d+),') { if ([int]$Matches[1] -gt 0) { $protected[$cur] = $true } }
            elseif ($l -match '^units run: \d+, not run .*: (\d+)$') { if ([int]$Matches[1] -gt 0) { $protected[$cur] = $true } }
        }
    }
    $tier = New-Object 'int[]' $n         # 0 = never cut, 1 accepted red, 2 still red, 3 other low-value
    for ($i = 0; $i -lt $n; $i++) {
        if ($sec[$i] -lt 0 -or $protected[$sec[$i]] -or $src[$i] -clike "REPO *" -or $src[$i].Trim() -eq "") { continue }
        if ($src[$i] -like "accepted red:*") { $tier[$i] = 1 }
        elseif ($src[$i] -like "still red:*") { $tier[$i] = 2 }
        elseif ($src[$i] -like "note:*") { $tier[$i] = 3 }
    }
    $tail = $(if ("" + $FullPath -ne "") { ConvertTo-HordeNightlyText ("Full report: " + $FullPath) } else { "" })
    $cutSet = @{}
    $build = {
        param($withNote)
        $out = New-Object System.Collections.Generic.List[string]
        $done = @{}
        for ($i = 0; $i -lt $n; $i++) {
            if (-not $cutSet.ContainsKey($i)) { $out.Add($src[$i]); continue }
            $s = $sec[$i]
            if ($done.ContainsKey($s)) { continue }
            $done[$s] = $true
            $a = 0; $st = 0; $o = 0
            for ($j = 0; $j -lt $n; $j++) { if ($sec[$j] -eq $s -and $cutSet.ContainsKey($j)) { if ($tier[$j] -eq 1) { $a++ } elseif ($tier[$j] -eq 2) { $st++ } else { $o++ } } }
            $msg = "... " + $a + " accepted-red and " + $st + " still-red lines cut"
            if ($o -gt 0) { $msg += " and " + $o + " other lines" }
            $out.Add($msg)
        }
        if ($withNote) { $out.Add("(over the limit: the lines of repos with newly red or unrun units are kept whole, the rest was cut as far as it goes)") }
        if ($tail -ne "") { $out.Add($tail) }
        return ($out -join "`n")
    }
    foreach ($t in 1, 2, 3) {
        if ((& $build $false).Length -le $Limit) { break }
        foreach ($i in @((($n - 1)..0) | Where-Object { $tier[$_] -eq $t })) {
            $cutSet[$i] = $true
            if ((& $build $false).Length -le $Limit) { break }
        }
    }
    $text = & $build $false
    if ($text.Length -gt $Limit) { $text = & $build $true }
    return $text
}

# ---------------------------------------------------------------------------------------------------------------
# T-0562: THE COMMIT STATUS. The night posts one GitHub commit status per repo, on the sha it tested, context
# "postmerge-net": the gate that decides whether an automated release may go reads it. This section DECIDES what to
# say (Get-HordeNightlyCommitStatus), finds the token (Read-HordeNightlyStatusToken), plans the posts
# (New-HordeNightlyStatusPlan: decided and token read, nothing sent) and sends them (Send-HordeNightlyStatusPlan, with
# the sender injected so no suite ever reaches GitHub). tools/NightlyNet.ps1 decides WHEN: only a night that wrote its
# report, never a refused, busy or failed one, never -Plan.
#   success  the repo's night ran complete (something ran, no incomplete note, no unit unrun, nothing hung, guards green
#            or none, "nothing owed" only when every merge of a known range is in the checked record, no unit that had a
#            verdict last night and gave none tonight: a self-skip or a skip for a missing need) and NO
#            unit is newly red and every still-red unit is a KNOWN one (below). Units skipped because the night lacks their
#            need do not count against it. A newly red the bisect calls flaky is a failure all the same.
#   failure  any newly red unit, a red unit with no verdict last night (red now), a still-red unit nobody accepted, or
#            the repo-wide guards RED.
#   error    nothing to report as red but the night proves nothing: nothing ran, incomplete, a unit unrun or hung, guards
#            that could not run or that read oddly, a coverage finding, or a row too malformed to judge (it fails closed).
# KNOWN STILL-RED, NOT ANY STILL-RED (review of PR 530). GitHub keeps only the newest status of a sha, so a unit red at
# sha X that gave failure on night N must not give success for X on night N+1 just because it is then "still red".
# state.json keeps acceptedReds: unit -> { by, at, task, reason }. A still-red unit counts toward success only when it is
# in the set. The set is seeded ONCE, the first night the field is absent (tonight's still-red units, by "seed", reason
# "first night baseline"); after that a unit enters it ONLY through tools/nightly/Accept-NightlyRed.ps1, which records
# who, when, the owning task and why. It leaves the set when it stops being red, and never comes back on its own.
# A MISSING TOKEN POSTS NOTHING. The release gate reads a missing status as a fail, so a night without a token never
# looks like a pass. The token is read from a file only, is never logged, echoed or put in the report, and a failed post
# is cut to its HTTP status and message. A fine-grained token covers one owner, so the lookup is per owner first.
# ---------------------------------------------------------------------------------------------------------------

function Get-HordeNightlyRowField {
    # An optional field of a repo row, or the default: rows from older callers lack some, and strict mode refuses a missing one.
    param($Row, [string]$Name, $Default = $null)
    if ($null -ne $Row -and $Row.PSObject.Properties[$Name]) { return $Row.$Name }
    return $Default
}

function Get-HordeNightlyAcceptedNames {
    # The unit names of an accepted-reds set: a dictionary's keys, or the strings of a plain list. $null is none.
    param($Accepted)
    if ($null -eq $Accepted) { return @() }
    if ($Accepted -is [System.Collections.IDictionary]) { return @(@($Accepted.Keys) | ForEach-Object { "" + $_ }) }
    return @(@($Accepted) | Where-Object { "" + $_ -ne "" } | ForEach-Object { "" + $_ })
}

function Get-HordeNightlyAcceptance {
    # The accepted reds in force tonight, from what state.json stored (-Stored: unit -> { by; at; task; reason }, or $null when the field
    # is ABSENT) and tonight's compare. Absent: the first night after the field came in, so the baseline is tonight's still-red
    # units (red tonight AND red last night), each recorded as by "seed" on -Date with the reason "first night baseline"; -baselineSet says so.
    # Present, even empty: NOTHING is added, here or anywhere but Add-HordeNightlyAcceptedRed. -> { accepted (hashtable); baselineSet }.
    param($Stored, $Compare, [string]$Date = "", [string]$SeededAt = "")
    $acc = @{}
    if ($null -eq $Stored -and "" + $SeededAt -ne "") {
        # THE SEED HAPPENS ONCE (review 2): the marker says it did, so a set that is missing now was DROPPED. It is empty, said in the report, never re-seeded.
        return [pscustomobject]@{ accepted = $acc; baselineSet = $false; dropped = $true }
    }
    if ($null -eq $Stored) {
        foreach ($u in @($Compare.stillRed)) { if ("" + $u -ne "") { $acc["" + $u] = [pscustomobject]@{ by = "seed"; at = $Date; task = ""; reason = "first night baseline" } } }
        return [pscustomobject]@{ accepted = $acc; baselineSet = $true; dropped = $false }
    }
    if ($Stored -is [System.Collections.IDictionary]) { foreach ($k in @($Stored.Keys)) { $acc["" + $k] = $Stored[$k] } }
    return [pscustomobject]@{ accepted = $acc; baselineSet = $false; dropped = $false }
}

function Read-HordeNightlySeedMarker {
    # The date the accepted set was seeded, from the marker beside state.json (state.json.seeded), "" when it never was. A marker that is there but empty or
    # unreadable still says the seed happened ("unknown"): the question is only whether to seed, and the answer then is no.
    param([string]$StatePath)
    $f = $StatePath + ".seeded"
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return "" }
    try { $t = ("" + [System.IO.File]::ReadAllText($f)).Trim() } catch { return "unreadable" }
    if ($t -eq "") { return "unknown" }
    return $t
}

function Write-HordeNightlySeedMarker {
    # Written on the first seed, with a temp file and a move; never moved or rewritten once it is there. It lives outside state.json on purpose: a writer that
    # drops the accepted set from state.json cannot drop what says the seed was made.
    param([string]$StatePath, [string]$Date)
    $f = $StatePath + ".seeded"
    if (Test-Path -LiteralPath $f) { return }
    $tmp = $f + ".tmp"
    [System.IO.File]::WriteAllText($tmp, $Date)
    Move-Item -LiteralPath $tmp -Destination $f -Force
}

function Read-HordeNightlyCheckedShas {
    # The mergeShas of guards-checked.jsonl's text, as an exact-case set (the same reading cli/Merge.ps1 Read-HordeMergeCheckedShas makes: a line with a
    # 40 hex mergeSha clears that merge whatever its result says, a damaged line clears nothing).
    param([string]$Text)
    $set = New-Object System.Collections.Hashtable([System.StringComparer]::Ordinal)
    foreach ($raw in @(("" + $Text) -split "\r?\n")) {
        if ($raw.Trim() -eq "") { continue }
        $e = $null
        try { $e = ConvertFrom-HordeJson $raw } catch { continue }
        if ($null -ne $e -and $e -is [pscustomobject] -and $e.PSObject.Properties["mergeSha"] -and ("" + $e.mergeSha) -cmatch '\A[0-9a-f]{40}\z') { $set["" + $e.mergeSha] = $true }
    }
    return $set
}

function Get-HordeNightlyUncheckedMergeCount {
    # How many of the night's merges (each with a .sha) are in no checked record: those a guard run never covered.
    param([object[]]$Merges, $Checked)
    $n = 0
    foreach ($m in @($Merges)) { if ($null -ne $m -and -not $Checked.ContainsKey("" + $m.sha)) { $n++ } }
    return $n
}

function Add-HordeNightlyAcceptedRed {
    # THE ONE WAY INTO THE ACCEPTED SET beside the seed (M, 2026-12-03): an explicit act that records who, when, the task that owns the red and why.
    # -State: what Read-HordeNightlyStateFile gave. -> { ok; why; state } with the state to save (a copy) when ok, and never a change when not.
    # Refused: a malformed field, a unit that is not red in the last saved verdicts, a state with no accepted set yet (the seed comes first),
    # a unit already in the set.
    param($State, [string]$Unit, [string]$Task, [string]$By, [string]$Reason, [string]$At)
    $no = { param($w) return [pscustomobject]@{ ok = $false; why = $w; state = $State } }
    if ("" + $Unit -eq "") { return (& $no "the unit id is missing") }
    if ("" + $Task -notmatch '^T-\d{4,5}$') { return (& $no "the task must be a task id like T-0562") }
    if ("" + $By -notmatch '^[A-Za-z][A-Za-z0-9_-]{0,15}$') { return (& $no "who (-By) must be a lane letter or name of up to 16 letters, digits, dash or underscore") }
    $why = ("" + $Reason).Trim()
    if ($why -eq "" -or $why.Length -gt 200 -or $why -notmatch '^[\x20-\x7E]+$') { return (& $no "the reason must be 1 to 200 characters of plain one-line text") }
    if ("" + $At -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') { return (& $no "the time must be UTC like 2026-12-03T14:05:00Z") }
    if ($null -eq $State -or -not ($State.units -is [System.Collections.IDictionary])) { return (& $no "the state has no unit verdicts") }
    if ($null -eq $State.acceptedReds) { return (& $no "the state has no baseline yet: the first night after the accepted set came in seeds it, and nothing is accepted before that") }
    # ANY exact key of the saved verdicts (a pytest node id may be long or not ASCII), matched case-sensitively: the hashtables of the state ignore case, so
    # the exact key is looked up by hand and stored as it is spelled there.
    $exact = @($State.units.Keys | Where-Object { $_ -ceq $Unit })
    if ($exact.Count -eq 0) {
        $near = @($State.units.Keys | Where-Object { $_ -eq $Unit })
        if ($near.Count -gt 0) { return (& $no ("'" + $Unit + "' differs only in case from the saved unit '" + $near[0] + "': give the exact id")) }
        return (& $no ("'" + $Unit + "' is not in the last saved verdicts"))
    }
    $key = "" + $exact[0]
    if (("" + $State.units[$key]) -cne "red") { return (& $no ("'" + $key + "' is not red in the last saved verdicts (it is " + $State.units[$key] + ")")) }
    if ($State.acceptedReds.ContainsKey($key)) { return (& $no ("'" + $key + "' is already accepted (by " + $State.acceptedReds[$key].by + ")")) }
    $units = @{}; foreach ($k in @($State.units.Keys)) { $units[$k] = $State.units[$k] }
    $acc = @{}; foreach ($k in @($State.acceptedReds.Keys)) { $acc[$k] = $State.acceptedReds[$k] }
    $acc[$key] = [pscustomobject]@{ by = $By; at = $At; task = $Task; reason = $why }
    $next = @{ lastTip = ("" + $State.lastTip); units = $units; pending = @($State.pending); acceptedReds = $acc }
    return [pscustomobject]@{ ok = $true; why = ""; state = $next }
}

function Read-HordeNightlyStateFile {
    # state.json as data: @{ lastTip; units; pending; acceptedReds } where acceptedReds is $null when the file has none (the field is absent
    # or null: the seed is owed) and otherwise unit -> { by; at; task; reason }. A file that cannot be read is an EMPTY state, said through -Say,
    # unless -Strict, which throws instead (the accept tool never works from a guess).
    param([string]$Path, [scriptblock]$Say = $null, [switch]$Strict)
    $s = @{ lastTip = ""; units = @{}; pending = @(); acceptedReds = $null }
    if (-not (Test-Path -LiteralPath $Path)) { return $s }
    try {
        $o = ConvertFrom-HordeJson ([System.IO.File]::ReadAllText($Path))
        $s.lastTip = "" + $o.lastTip
        foreach ($p in $o.units.PSObject.Properties) { $s.units["" + $p.Name] = "" + $p.Value }
        if ($o.PSObject.Properties["pending"]) { $s.pending = @(@($o.pending) | Where-Object { "" + $_ -ne "" } | ForEach-Object { "" + $_ }) }
        if ($o.PSObject.Properties["acceptedReds"] -and $null -ne $o.acceptedReds) {
            $m = @{}
            foreach ($p in $o.acceptedReds.PSObject.Properties) {
                $v = $p.Value
                $rec = [pscustomobject]@{ by = ""; at = ""; task = ""; reason = "" }
                foreach ($f in @("by", "at", "task", "reason")) { if ($null -ne $v -and $v.PSObject.Properties[$f]) { $rec.$f = "" + $v.$f } }
                $m["" + $p.Name] = $rec
            }
            $s.acceptedReds = $m
        }
    } catch {
        if ($Strict) { throw }
        if ($null -ne $Say) { & $Say ("state unreadable, treated as empty: " + $Path + ": " + $_.Exception.Message) }
        return @{ lastTip = ""; units = @{}; pending = @(); acceptedReds = $null }
    }
    return $s
}

function Write-HordeNightlyStateFile {
    # The state to disk the way the net always has: a temp file beside it, then a move over the file, so a crash leaves the old state whole.
    param([string]$Path, $State)
    $u = [ordered]@{}
    foreach ($k in (@($State.units.Keys) | Sort-Object)) { $u[$k] = $State.units[$k] }
    $a = [ordered]@{}
    if ($State.ContainsKey("acceptedReds") -and $null -ne $State.acceptedReds) {
        foreach ($k in (@($State.acceptedReds.Keys) | Sort-Object)) { $r = $State.acceptedReds[$k]; $a[$k] = [ordered]@{ by = "" + $r.by; at = "" + $r.at; task = "" + $r.task; reason = "" + $r.reason } }
    }
    $doc = [ordered]@{ lastTip = $State.lastTip; units = $u; pending = @($State.pending) }
    if ($State.ContainsKey("acceptedReds") -and $null -ne $State.acceptedReds) { $doc["acceptedReds"] = $a }
    $text = ($doc | ConvertTo-Json -Depth 5)
    $tmp = $Path + ".tmp"
    [System.IO.File]::WriteAllText($tmp, $text)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Get-HordeNightlyGuardsOutputState {
    # What the net keeps of the guards wrapper (tools/nightly/guards-wrap.ps1): from the gate's exit code and the wrapper's own output.
    # -> { state }. 0 green or NOTHING OWED (the wrapper's last "guards-wrap:" line says which), 1 RED, 125 or 128 not run, else could not run.
    param($Code, [switch]$TimedOut, [string]$Output = "")
    $lines = @(("" + $Output) -split "`r?`n")
    $state = "could not run"
    if (-not $TimedOut) {
        $c = $(if ($null -eq $Code -or "" + $Code -eq "") { -1 } else { [int]$Code })
        if ($c -eq 0) {
            $state = "green"
            $stateLines = @($lines | Where-Object { $_ -like "guards-wrap: *" -and $_ -notlike "guards-wrap: A GUARD WALK STOPPED*" })
            if ($stateLines.Count -gt 0 -and ("" + $stateLines[$stateLines.Count - 1]).Trim() -ceq "guards-wrap: nothing owed") { $state = "nothing owed" }
        }
        elseif ($c -eq 1) { $state = "RED" }
        elseif ($c -eq 125 -or $c -eq 128) { $state = "not run (no slot or no night)" }
    }
    return [pscustomobject]@{ state = $state }
}

function Get-HordeNightlyStatusRowProblem {
    # "" when a repo row has every field the status needs, else the first one missing (fail closed): compare (with newlyRed, stillRed, hung),
    # unrunCount, suiteCount, incomplete, acceptedReds, and guards with a state that is not empty.
    param($Row)
    if ($null -eq $Row) { return "the row" }
    foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {
        if ((-not $Row.PSObject.Properties[$n]) -or ($n -cne "incomplete" -and $null -eq $Row.$n)) { return $n }
    }
    foreach ($n in @("newlyRed", "stillRed", "hung")) { if (-not $Row.compare.PSObject.Properties[$n]) { return ("compare." + $n) } }
    if (-not $Row.guards.PSObject.Properties["state"] -or ("" + $Row.guards.state).Trim() -eq "") { return "guards.state" }
    $i = 0
    foreach ($n in @("unrunCount", "suiteCount")) { if (-not [int]::TryParse(("" + $Row.$n), [ref]$i)) { return $n } }
    return ""
}

function Format-HordeNightlyStatusDescription {
    # "night <stem>: <counts>; report <name>" in at most 140 ASCII characters. THE REPORT NAME IS ALWAYS KEPT: what is cut is the counts, from
    # their end. Only a report name that alone is over 140 is cut (it never is: it is a date and .txt).
    param([string]$ReportName, [string[]]$Parts)
    $name = ("" + $ReportName) -replace "[^\x20-\x7E]", "?"
    $stem = $name -replace '\.[^.]*$', ''
    $tail = "; report " + $name
    if ($tail.Length -gt 140) { $tail = $tail.Substring(0, 140) }
    $head = "night " + $stem + ": " + (@($Parts) -join ", ")
    $room = 140 - $tail.Length
    if ($head.Length -gt $room) { $head = $head.Substring(0, [Math]::Max(0, $room)) }
    return ($head + $tail)
}

function Get-HordeNightlyCommitStatus {
    # One repo row (the shape New-HordeNightlyReport takes, plus acceptedReds) and the report file's name -> { state; description }.
    # See the section header for the rules. -CoverageFloorPercent: a repo Get-HordeNightlyCoverageFindings names is an error.
    param($Row, [string]$ReportName, [int]$CoverageFloorPercent = 0)
    $problem = Get-HordeNightlyStatusRowProblem -Row $Row
    $count = { param($Obj, $Name) $v = $null; if ($null -ne $Obj -and $Obj.PSObject.Properties[$Name]) { $v = @($Obj.$Name) }; if ($null -eq $v) { return 0 }; return @($v | Where-Object { "" + $_ -ne "" }).Count }
    if ($problem -ne "") {
        # A row too broken to judge is an error, unless what it does show is a red unit: the red is the news.
        $c0 = Get-HordeNightlyRowField $Row "compare"
        $st0 = $(if ((& $count $c0 "newlyRed") + (& $count $c0 "newRed") -gt 0) { "failure" } else { "error" })
        return [pscustomobject]@{ state = $st0; description = (Format-HordeNightlyStatusDescription -ReportName $ReportName -Parts @(("malformed row (no " + $problem + ")"))) }
    }
    $c = $Row.compare
    $newly = (& $count $c "newlyRed") + (& $count $c "newRed")
    $culprits = @(@(Get-HordeNightlyRowField $Row "culprits" @()) | Where-Object { $null -ne $_ }).Count
    if ($culprits -gt $newly) { $newly = $culprits }
    $still = @(@($c.stillRed) | Where-Object { "" + $_ -ne "" })
    $known = Get-HordeNightlyAcceptedNames $Row.acceptedReds
    $unaccepted = @($still | Where-Object { $known -cnotcontains ("" + $_) }).Count
    $hung = & $count $c "hung"
    $selfSkipped = & $count $c "selfSkipped"
    $skipRed = & $count $c "skipWasRed"
    $skipGreen = & $count $c "skipWasGreen"
    $skippedRed = & $count $c "skippedWasRed"
    $unrun = [int]$Row.unrunCount
    $run = [int]$Row.suiteCount
    $incomplete = "" + $Row.incomplete
    $gs = "" + $Row.guards.state
    $guardsRed = ($gs -ceq "RED")
    $nothingOwed = ($gs -ceq "nothing owed")
    $guardsBad = (-not $guardsRed -and -not $nothingOwed -and $gs -cne "green" -and $gs -notlike "no repo-wide guard*")
    # NOTHING OWED is only rightly nothing when every merge of the night's range is in the checked record (a guard run by day at idle clears them),
    # and the range is known at all: lastTip blanked (the first night, a rewritten history) means no range, so no vouching.
    $lastTip = "" + (Get-HordeNightlyRowField $Row "lastTip" "")
    $unchecked = -1
    $uc = Get-HordeNightlyRowField $Row "uncheckedMerges" $null
    $ucv = 0
    if ($null -ne $uc -and [int]::TryParse(("" + $uc), [ref]$ucv)) { $unchecked = $ucv }
    $oddNothing = ($nothingOwed -and ($lastTip -eq "" -or $unchecked -ne 0))
    $cover = @(Get-HordeNightlyCoverageFindings -Repos @($Row) -FloorPercent $CoverageFloorPercent).Count
    $state = "success"
    if ($newly -gt 0 -or $unaccepted -gt 0 -or $guardsRed) { $state = "failure" }
    elseif ($run -le 0 -or $incomplete -ne "" -or $unrun -gt 0 -or $hung -gt 0 -or $guardsBad -or $oddNothing -or $skipRed -gt 0 -or $skipGreen -gt 0 -or $skippedRed -gt 0 -or $cover -gt 0) { $state = "error" }
    $parts = @(("" + $run + " run"), ("" + $newly + " newly red"), ("" + $still.Count + " still red"))
    if ($unaccepted -gt 0) { $parts += ("" + $unaccepted + " unaccepted") }
    if ($selfSkipped -gt 0) { $parts += ("" + $selfSkipped + " self-skipped") }
    if ($skipRed + $skipGreen -gt 0) { $parts += ("" + ($skipRed + $skipGreen) + " lost their verdict") }
    if ($skippedRed -gt 0) { $parts += ("" + $skippedRed + " skipped for a need, red last night") }
    if ($incomplete -ne "") { $parts += "incomplete" }
    if ($unrun -gt 0) { $parts += ("" + $unrun + " not run") }
    if ($hung -gt 0) { $parts += ("" + $hung + " hung") }
    if ($guardsRed) { $parts += "guards RED" }
    elseif ($guardsBad) { $parts += "guards not run" }
    if ($oddNothing) { $parts += $(if ($lastTip -eq "") { "guards owed nothing, merge range unknown" } elseif ($unchecked -lt 0) { "guards owed nothing, checked record unknown" } else { "guards owed nothing, " + $unchecked + " merges unchecked" }) }
    if ($cover -gt 0 -and $run -gt 0) { $parts += "under the coverage floor" }
    return [pscustomobject]@{ state = $state; description = (Format-HordeNightlyStatusDescription -ReportName $ReportName -Parts $parts) }
}

function Read-HordeNightlyStatusToken {
    # The token for one owner, from FILES in -Dir only: github-status.<owner in lower case>.token first, else
    # github-status.token. An empty or whitespace file is no token. -> { token; name }: token is "" when there is none, name is
    # the file's own name (never its content). An owner with anything but letters, digits, dot, dash and underscore reads no file.
    param([string]$Dir, [string]$Owner)
    $none = [pscustomobject]@{ token = ""; name = "" }
    if ("" + $Owner -notmatch '^[A-Za-z0-9_.-]+$') { return $none }
    foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"), "github-status.token")) {
        try {
            $f = Join-Path $Dir $name
            if (Test-Path -LiteralPath $f -PathType Leaf) {
                $t = ("" + [System.IO.File]::ReadAllText($f)).Trim()
                if ($t -ne "") { return [pscustomobject]@{ token = $t; name = $name } }
            }
        } catch { }
    }
    return $none
}

function Invoke-HordeNightlyStatusRequest {
    # The real sender: one POST with a timeout; throws on a refused connection, a timeout or any answer that is not 2xx. System.Net.HttpWebRequest and
    # not Invoke-RestMethod: Windows PowerShell 5.1's refuse User-Agent and Accept inside -Headers, and it follows redirects, which would carry the token
    # to wherever it is sent. Nothing here puts a header in a message: the throw names the HTTP status and its reason phrase only.
    param([string]$Uri, $Headers, [string]$Body, [int]$TimeoutSeconds = 30)
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $req = [System.Net.HttpWebRequest]::Create($Uri)
    $req.Method = "POST"
    $req.Timeout = $TimeoutSeconds * 1000
    $req.AllowAutoRedirect = $false
    $req.UserAgent = "" + $Headers["User-Agent"]
    $req.Accept = "" + $Headers["Accept"]
    $req.ContentType = "application/json"
    $req.Headers.Add("Authorization", ("" + $Headers["Authorization"]))
    if ($req.RequestUri.IsLoopback) { $req.Proxy = $null }
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Body)
    $req.ContentLength = $bytes.Length
    $resp = $null
    try {
        $rs = $req.GetRequestStream()
        try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
        $resp = $req.GetResponse()
    } catch [System.Net.WebException] {
        $resp = $_.Exception.Response
        if ($null -eq $resp) { throw ("no answer from the host (" + $_.Exception.Status + ")") }
    }
    $code = 0; $why = ""
    try { $code = [int]$resp.StatusCode; $why = "" + $resp.StatusDescription } finally { $resp.Close() }
    if ($code -lt 200 -or $code -ge 300) { throw ("HTTP " + $code + " " + $why) }
}

function Get-HordeNightlyStatusErrorText {
    # What a failed post may say: the HTTP status and the message, cut short, with the token and any header scrubbed out.
    # The request is never part of it. -> one ASCII line of at most 120 characters.
    param($ErrorRecord, [string]$Token)
    $code = ""
    try {
        $r = $ErrorRecord.Exception.Response
        if ($null -ne $r -and $r.PSObject.Properties["StatusCode"]) { $code = "HTTP " + [int]$r.StatusCode + ": " }
    } catch { }
    $m = "" + $ErrorRecord.Exception.Message
    if ($Token -ne "") { $m = $m.Replace($Token, "***") }
    $m = $m -replace '(?i)\b(Bearer|Basic)\s+\S+', '***'
    $m = $m -replace '(?i)authorization\S*', 'header'
    $t = ConvertTo-HordeNightlyText ($code + $m)
    if ($t.Length -gt 120) { $t = $t.Substring(0, 120) }
    return $t
}

function Send-HordeNightlyCommitStatus {
    # POST <ApiBase>/repos/OWNER/REPO/statuses/SHA with { state, context "postmerge-net", description }.
    # -ApiBase: https://api.github.com, or http on this machine (127.0.0.1 or localhost, a port) for the suite's stand-in; any other is refused, so
    # the token never goes anywhere else. -Sender: a scriptblock ($Uri, $Headers, $Body, $TimeoutSeconds) that throws on failure; default the real one.
    # Never throws. -> one short line saying posted or NOT posted and why; it never holds the token or a header.
    param([string]$Repo, [string]$Sha, [string]$State, [string]$Description, [string]$Token, [scriptblock]$Sender = $null, [int]$TimeoutSeconds = 30, [string]$ApiBase = "https://api.github.com")
    $short = Format-HordeNightlySha $Sha
    $who = "postmerge-net " + $Repo + " " + $short + ": "
    try {
        if ("" + $Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { return ("postmerge-net " + (ConvertTo-HordeNightlyText $Repo) + ": NOT posted: not OWNER/REPO") }
        if ("" + $Sha -notmatch '^[0-9a-fA-F]{7,64}$') { return ("postmerge-net " + $Repo + ": NOT posted: no tested sha") }
        if ("" + $Token -eq "") { return ("postmerge-net " + $Repo + ": NOT posted: no token") }
        if ("" + $ApiBase -notmatch '^(https://api\.github\.com|http://(127\.0\.0\.1|localhost):\d{1,5})/?$') { return ("postmerge-net " + $Repo + ": NOT posted: the API base is not GitHub or this machine") }
        $uri = $ApiBase.TrimEnd("/") + "/repos/" + $Repo + "/statuses/" + $Sha
        $headers = @{ "Authorization" = ("Bearer " + $Token); "Accept" = "application/vnd.github+json"; "User-Agent" = "horde-nightly-net" }
        $body = (@{ state = $State; context = "postmerge-net"; description = $Description } | ConvertTo-Json -Compress)
        if ($null -ne $Sender) { [void](& $Sender -Uri $uri -Headers $headers -Body $body -TimeoutSeconds $TimeoutSeconds) }
        else { Invoke-HordeNightlyStatusRequest -Uri $uri -Headers $headers -Body $body -TimeoutSeconds $TimeoutSeconds }
        return ($who + $State + " posted")
    } catch {
        return ($who + "NOT posted: " + (Get-HordeNightlyStatusErrorText -ErrorRecord $_ -Token $Token))
    }
}

function New-HordeNightlyStatusPlan {
    # DECIDE, send nothing. One item per repo row: { repo; sha; state; description; token; line; baselineText }. The token is read here (per owner,
    # Read-HordeNightlyStatusToken) and kept in the item only to be sent; -line is what the report may say (it never holds the token): no token means
    # the line says "no status token: no commit status posted" with the repo, and the send step posts nothing for it. Never throws.
    param([object[]]$Rows, [string]$ReportName, [string]$TokenDir, [int]$CoverageFloorPercent = 0)
    $items = @()
    foreach ($r in @($Rows)) {
        $repo = "" + (Get-HordeNightlyRowField $r "repo" "")
        $sha = "" + (Get-HordeNightlyRowField $r "tip" "")
        $item = [pscustomobject]@{ repo = $repo; sha = $sha; state = "error"; description = ""; token = ""; line = ""; baselineText = "" }
        try {
            $owner = ($repo -split "/")[0]
            $tok = Read-HordeNightlyStatusToken -Dir $TokenDir -Owner $owner
            $s = Get-HordeNightlyCommitStatus -Row $r -ReportName $ReportName -CoverageFloorPercent $CoverageFloorPercent
            $item.state = $s.state; $item.description = $s.description; $item.token = $tok.token
            if ($true -eq (Get-HordeNightlyRowField $r "baselineSet" $false)) { $item.baselineText = " (baseline set: " + @(Get-HordeNightlyAcceptedNames (Get-HordeNightlyRowField $r "acceptedReds")).Count + " known reds seeded)" }
            if ($tok.token -eq "") { $item.line = "postmerge-net " + $repo + ": no status token: no commit status posted" }
            else { $item.line = "postmerge-net " + $repo + " " + (Format-HordeNightlySha $sha) + ": " + $s.state + " decided, posting next" + $item.baselineText }
        } catch { $item.line = "postmerge-net " + $repo + ": NOT posted: " + (Get-HordeNightlyStatusErrorText -ErrorRecord $_ -Token "") }
        $item.line = ConvertTo-HordeNightlyText $item.line
        $items += $item
    }
    return @($items)
}

function Send-HordeNightlyStatusPlan {
    # Send what New-HordeNightlyStatusPlan decided. -> one line per item, in order: posted, NOT posted and why, or the plan's own no-token line.
    # Never throws.
    param([object[]]$Plan, [scriptblock]$Sender = $null, [string]$ApiBase = "https://api.github.com")
    $lines = @()
    foreach ($i in @($Plan)) {
        try {
            if ("" + $i.token -eq "") { $lines += ("" + $i.line); continue }
            $lines += ((Send-HordeNightlyCommitStatus -Repo $i.repo -Sha $i.sha -State $i.state -Description $i.description -Token $i.token -Sender $Sender -ApiBase $ApiBase) + $i.baselineText)
        } catch { $lines += ("postmerge-net " + (ConvertTo-HordeNightlyText ("" + $i.repo)) + ": NOT posted: " + (Get-HordeNightlyStatusErrorText -ErrorRecord $_ -Token ("" + $i.token))) }
    }
    return @($lines | ForEach-Object { ConvertTo-HordeNightlyText $_ })
}

function Publish-HordeNightlyCommitStatuses {
    # Plan and send in one go, for a caller that has no report to write between the two. Never throws; one line per repo.
    param([object[]]$Rows, [string]$ReportName, [string]$TokenDir, [scriptblock]$Sender = $null, [int]$CoverageFloorPercent = 0, [string]$ApiBase = "https://api.github.com")
    return @(Send-HordeNightlyStatusPlan -Plan @(New-HordeNightlyStatusPlan -Rows $Rows -ReportName $ReportName -TokenDir $TokenDir -CoverageFloorPercent $CoverageFloorPercent) -Sender $Sender -ApiBase $ApiBase)
}

# ---------------------------------------------------------------------------------------------------------------
# T-0397: THE MISSED-RUN WATCHER (tools/nightly/NightlyWatch.ps1). A separate checker, run once each morning by its
# own scheduled task, that judges the night that began yesterday at 22:00 by the evidence the nightly net left on
# disk, and raises it so a person hears when the night did not run. The net's own refused-start tell (PR 420) lives
# inside the net, so it cannot catch a task that never fired, a disabled or deleted task, a PC that was off, a run
# killed midway or a tell that failed. Everything impure (clock, files, the task XML, the senders) is injected.
# THE WATCHER NEVER SAYS A RUN WAS RIGHT: only whether it happened and was reported.
# ---------------------------------------------------------------------------------------------------------------

function Get-HordeNightlyRetryDecision {
    # Should the logon retry run the net now? (T-0397; tools/nightly/NightlyRetry.ps1.) Decided from evidence only, in this
    # order, and the first condition that fails decides: "outside the night window", "too little time" (fewer than
    # -MinMinutes before the run cutoff: 180, because the net runs its units fewest first at up to 25 minutes each and a
    # shorter run is a sliver that reads like a normal night), "report exists", "final report exists" (a FAILED, BUSY or
    # REFUSED file for the night), "already retried" (a marker for the night exists, whatever it holds: an unreadable or
    # corrupt one counts, so a broken marker can never make a loop), "net is running" (its lock is held; the net's own
    # lock stays the real guard). { run; condition; night; minutesLeft }. Only a night with none of those runs.
    param([datetime]$Now, [string[]]$ReportNames = @(), [bool]$MarkerExists = $false, [bool]$NetAlive = $false, [int]$MinMinutes = 180, [int]$ReportReserveMinutes = 15)
    $night = Get-HordeNightlyNightLabel -Time $Now
    $names = @($ReportNames | ForEach-Object { ("" + $_).ToLowerInvariant() })
    $left = [int][math]::Floor((Get-HordeNightlyRunCutoff -Now $Now -ReportReserveMinutes $ReportReserveMinutes).Subtract($Now).TotalMinutes)
    $cond = "run"
    if (-not (Test-HordeNightlyWindow -Now $Now)) { $cond = "outside the night window" }
    elseif ($left -lt $MinMinutes) { $cond = "too little time" }
    elseif ($names -contains ($night + ".txt")) { $cond = "report exists" }
    elseif ($names -contains ($night + "-failed.txt") -or $names -contains ($night + "-busy.txt") -or $names -contains ($night + "-refused.txt")) { $cond = "final report exists" }
    elseif ($MarkerExists) { $cond = "already retried" }
    elseif ($NetAlive) { $cond = "net is running" }
    return [pscustomobject]@{ run = ($cond -ceq "run"); condition = $cond; night = $night; minutesLeft = $left }
}

function Get-HordeNightlyWatchNight {
    # The night to judge at -Now: the one that began yesterday at 22:00 LOCAL, by the calendar (a clock-change day is 23
    # or 25 hours long, so the date is walked, never a count of hours). Before 07:30 that night is still running, so the
    # one before it is judged. { date (yyyy-MM-dd); start; end }.
    param([datetime]$Now, [int]$EndHour = 7, [int]$EndMinute = 30)
    # The night that ended before Now is the one before the night Now belongs to (the same label the net writes).
    $night = [datetime]::ParseExact((Get-HordeNightlyNightLabel -Time $Now -EndHour $EndHour -EndMinute $EndMinute), "yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture).AddDays(-1)
    return [pscustomobject]@{
        date  = $night.ToString("yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
        start = $night.AddHours(22)
        end   = $night.AddDays(1).AddHours($EndHour).AddMinutes($EndMinute)
    }
}

function Get-HordeNightlyWatchDates {
    # -Count dates (yyyy-MM-dd), newest first, starting at -Date and walking back by the calendar.
    param([string]$Date, [int]$Count = 14)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $d = [datetime]::ParseExact($Date, "yyyy-MM-dd", $inv)
    $out = @()
    for ($i = 0; $i -lt $Count; $i++) { $out += $d.AddDays(-$i).ToString("yyyy-MM-dd", $inv) }
    return @($out)
}

function Get-HordeNightlyWatchTaskFindings {
    # What is wrong with the scheduled task, from its XML (as schtasks /Query /XML or Export-ScheduledTask gives it).
    # An empty -TaskXml means the task could not be read: missing. Findings count even on a night that ran, because the
    # next night is what they threaten: a disabled task, a trigger that is off, no trigger, or a StartBoundary that
    # carries an offset or a Z (it pins one UTC instant, so the start moves an hour at every clock change: 11-01 to 11-03).
    param([string]$TaskXml = "", [string]$Kind = "")
    if ("" + $TaskXml -eq "") { return @("the scheduled task is missing or could not be read") }
    $doc = New-Object System.Xml.XmlDocument
    try { $doc.LoadXml($TaskXml) } catch { return @("the scheduled task definition could not be parsed") }
    $found = @()
    $enabled = $doc.SelectSingleNode("//*[local-name()='Settings']/*[local-name()='Enabled']")
    if ($null -ne $enabled -and $enabled.InnerText.Trim() -ieq "false") { $found += "the scheduled task is disabled" }
    $triggers = @($doc.SelectNodes("//*[local-name()='Triggers']/*"))
    if ($triggers.Count -eq 0) { $found += "the scheduled task has no trigger" }
    foreach ($t in $triggers) {
        $te = $t.SelectSingleNode("*[local-name()='Enabled']")
        if ($null -ne $te -and $te.InnerText.Trim() -ieq "false") { $found += "a trigger of the scheduled task is disabled" }
        $sb = $t.SelectSingleNode("*[local-name()='StartBoundary']")
        if ($null -ne $sb -and $sb.InnerText.Trim() -match '(Z|[+-]\d\d:?\d\d)$') { $found += ("a trigger StartBoundary carries an offset (" + $sb.InnerText.Trim() + "), so the start moves at a clock change") }
    }
    # T-0655, STALE TASKS REPORT THEMSELVES. The night now ends at 07:30, but a task registered before that keeps its old
    # settings until its registrar is run again: a net task with an 8 h 30 min limit is stopped by the scheduler at 06:30, a
    # watcher at 07:15 judges a night still running. -Kind says which task this XML is: "net" or "retry" (the execution time
    # limit must be at least PT10H30M, ELAPSED time, so the 25-hour fall-back night still reaches 07:30 plus the report
    # reserve; PT0S is no limit) and "watch" (no daily trigger before 07:30, the end of the night). Any other kind adds nothing.
    if ($Kind -ceq "net" -or $Kind -ceq "retry") {
        $lim = $doc.SelectSingleNode("//*[local-name()='Settings']/*[local-name()='ExecutionTimeLimit']")
        if ($null -ne $lim) {
            $mins = ConvertFrom-HordeTaskDurationMinutes -Text $lim.InnerText.Trim()
            if ($null -ne $mins -and $mins -gt 0 -and $mins -lt 630) { $found += ("the scheduled task's execution time limit is " + $lim.InnerText.Trim() + ", below PT10H30M: it is stopped before the night ends at 07:30, so register it again with its Register script") }
        }
    }
    if ($Kind -ceq "watch") {
        foreach ($t in $triggers) {
            $sb = $t.SelectSingleNode("*[local-name()='StartBoundary']")
            if ($null -eq $sb) { continue }
            $m = [regex]::Match($sb.InnerText.Trim(), 'T(\d\d):(\d\d)')
            if ($m.Success -and ([int]$m.Groups[1].Value * 60 + [int]$m.Groups[2].Value) -lt 450) { $found += ("a trigger of the watcher task starts at " + $m.Groups[1].Value + ":" + $m.Groups[2].Value + ", before the night ends at 07:30, so it would call a night still running missed: register it again with Register-NightlyWatchTask.ps1") }
        }
    }
    return @($found | ForEach-Object { ConvertTo-HordeNightlyText $_ })
}

function ConvertFrom-HordeTaskDurationMinutes {
    # The minutes of an ISO 8601 duration as the task scheduler writes it (P1DT2H30M, PT10H30M, PT0S), or $null when it is not one.
    param([string]$Text)
    $m = [regex]::Match("" + $Text, '^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$')
    if (-not $m.Success -or $Text -ceq "P" -or $Text -ceq "PT") { return $null }
    $g = { param($i) if ($m.Groups[$i].Success) { [double]$m.Groups[$i].Value } else { 0.0 } }
    return ((& $g 1) * 1440 + (& $g 2) * 60 + (& $g 3) + (& $g 4) / 60)
}

function New-HordeNightlyWatchTriggers {
    # The watcher task's triggers (T-0460), built here so the suite can read the real trigger objects without registering
    # anything. 1: daily at -Hour:-Minute, StartBoundary wall-clock with no offset (Get-HordeNightlyTaskBoundary). 2: at
    # the logon of -UserId, after -LogonDelayMinutes. WHY THE SECOND: on 2026-11-10 Windows Update restarted the PC at
    # 20:29 and nobody logged on until 11:12 on 11-11. The task runs only while its user is logged on, so the 07:15 run was
    # skipped and StartWhenAvailable did NOT catch it up at the logon: the scheduler's cache shows no launch at all (last
    # run still 11-10 07:15, last error 0, one missed run). StartWhenAvailable covers a PC that was off or a scheduler that
    # was down, not a PC that was on with nobody logged on. A run at logon judges the last finished night (before 07:30
    # that is the night before the running one), and the watch state makes a second run of the same morning a duplicate.
    # The delay leaves the network and the fleet's terminal time to come back after a boot, so the tell can land.
    param([datetime]$First, [int]$Hour = 8, [int]$Minute = 0, [string]$UserId = "", [ValidateRange(0, 60)][int]$LogonDelayMinutes = 5)
    if ("" + $UserId -eq "") { throw "-UserId is required: the logon trigger is for one user, never every logon" }
    $daily = New-ScheduledTaskTrigger -Daily -At $First.Date.AddHours($Hour).AddMinutes($Minute)
    # Set the string itself: whatever the cmdlet wrote, the stored boundary is exactly the offset-free one.
    $daily.StartBoundary = Get-HordeNightlyTaskBoundary -Date $First.Date -Hour $Hour -Minute $Minute
    $logon = New-ScheduledTaskTrigger -AtLogOn -User $UserId
    $logon.Delay = "PT" + $LogonDelayMinutes + "M"
    return @($daily, $logon)
}

function Get-HordeNightlyWatchVerdict {
    # What happened to the night -Date, from the evidence only. -LogText is nightly.log, -ReportNames the file names in the
    # reports folder, -ReportText the night's report (for the headline), -PendingCount the findings M was not told
    # (state.json pending, summed over repos), -FolderMissing that the work folder is not there at all.
    # { date; status; missed; detail; incomplete; incompleteWhy }. status is one of RAN, NOT STARTED, REFUSED, FAILED,
    # BUSY, NOT REPORTED, NOT TOLD, TOO FEW; every one but RAN is MISSED. A night that RAN but headlines INCOMPLETE is not
    # missed; one whose headline says it is below the coverage floor is TOO FEW, and a person must hear.
    # -BootTime is the PC's last boot (local time, injected so the suite can test it; $null when unknown). A NOT REPORTED night
    # whose boot falls from the run's start to the window's end says the PC restarted and killed the run (rebootAt, "HH:mm");
    # a boot before the run began or after the window (the last boot can be a later one) claims nothing.
    param([string]$Date, [string]$LogText = "", [string[]]$ReportNames = @(), [string]$ReportText = "", [int]$PendingCount = 0, [bool]$FolderMissing = $false, $BootTime = $null)
    $names = @($ReportNames | ForEach-Object { ("" + $_).ToLowerInvariant() })
    $header = '\bnightly net (\d{4}-\d\d-\d\d): window (open|CLOSED)'
    $lines = @(("" + $LogText) -split "`r?`n")
    $openAt = -1; $closed = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], $header)
        if (-not $m.Success -or $m.Groups[1].Value -cne $Date) { continue }
        if ($m.Groups[2].Value -ceq "open") { $openAt = $i } else { $closed = $true }
    }
    # The run's own lines: from its window line to the next window line.
    $segment = @()
    if ($openAt -ge 0) {
        for ($i = $openAt + 1; $i -lt $lines.Count; $i++) {
            if ([regex]::IsMatch($lines[$i], $header)) { break }
            $segment += $lines[$i]
        }
    }
    $sent = (@($segment | Where-Object { $_ -match 'report sent to ' }).Count -gt 0)
    $tellFailed = (@($segment | Where-Object { $_ -match 'the tell to .* (failed with exit|is unconfirmed|ran past)|is not on the PATH|the report was not told' }).Count -gt 0)
    $haveReport = ($names -contains ($Date + ".txt"))
    $haveFailed = ($names -contains ($Date + "-failed.txt"))
    $haveBusy = ($names -contains ($Date + "-busy.txt"))
    $haveRefused = ($names -contains ($Date + "-refused.txt"))
    $status = ""; $detail = ""; $rebootAt = ""
    # The restart retry (tools/nightly/NightlyRetry.ps1) logs "nightly retry <date>:" when it starts the net once more.
    $retried = [regex]::IsMatch(("" + $LogText), ("(?m)\bnightly retry " + [regex]::Escape($Date) + ": "))
    if ($haveReport) {
        if ($sent) { $status = "RAN"; $detail = "the net started, wrote its report and the log shows it was sent to M" }
        else {
            $status = "NOT TOLD"
            $why = @()
            if ($tellFailed) { $why += "the log shows the tell failed" }
            if ($PendingCount -gt 0) { $why += ("" + $PendingCount + " findings are still pending in state.json") }
            if ($why.Count -eq 0) { $why += "the log has no report sent line" }
            $detail = "the net wrote its report but M was not told: " + ($why -join ", ")
        }
    }
    elseif ($haveFailed) { $status = "FAILED"; $detail = "the net started and failed: a FAILED report is in the report folder, and there is no report" }
    elseif ($haveBusy) { $status = "BUSY"; $detail = "the net found another run holding its lock and ran nothing (a run from an earlier night may be wedged)" }
    elseif ($openAt -ge 0) {
        $status = "NOT REPORTED"; $detail = "the net started (the log shows the window open) but there is no report: it was killed or crashed midway, or the PC was switched off"
        $runStart = [datetime]::MinValue; $winEnd = [datetime]::MinValue; $dayStart = [datetime]::MinValue
        $okDay = [datetime]::TryParseExact($Date, "yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$dayStart)
        if ($okDay -and $null -ne $BootTime) {
            $winEnd = $dayStart.AddDays(1).AddHours(7).AddMinutes(30)
            $runStart = $dayStart.AddHours(22)
            $ts = [regex]::Match($lines[$openAt], '^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)')
            if ($ts.Success) { $t = [datetime]::MinValue; if ([datetime]::TryParseExact($ts.Groups[1].Value, "s", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$t)) { $runStart = $t } }
            $boot = [datetime]$BootTime
            if ($boot -ge $runStart -and $boot -le $winEnd) {
                $rebootAt = $boot.ToString("HH:mm", [System.Globalization.CultureInfo]::InvariantCulture)
                $detail = "the net started (the log shows the window open) but there is no report: the PC restarted at " + $rebootAt + " and killed the run"
            }
        }
    }
    elseif ($closed -or $haveRefused) { $status = "REFUSED"; $detail = "the net was started outside its 22:00 to 07:30 window (the log shows the window CLOSED) and ran nothing" }
    else {
        $status = "NOT STARTED"
        $detail = "nightly.log has no line for this night with the window open: the task did not fire, or the PC was off"
        if ($FolderMissing) { $detail += " (the work folder does not exist)" }
        elseif ("" + $LogText -eq "" -and $names.Count -eq 0) { $detail += " (the work folder holds no log and no report)" }
    }
    if ($retried -and $status -cne "RAN") { $detail += " (a retry after a restart was also made that night)" }
    if ($status -ceq "RAN") {
        $thinHead = [regex]::Match((("" + $ReportText) -split "`r?`n")[0], 'BELOW THE COVERAGE FLOOR.*?(?:\.(?:\s|$)|$)')
        if ($thinHead.Success) { $status = "TOO FEW"; $detail = "the net ran and reported, but too little of it: " + $thinHead.Value.Trim().TrimEnd(".") }
    }
    $inc = $false; $incWhy = ""
    if ($status -ceq "RAN") {
        $head = (("" + $ReportText) -split "`r?`n")[0]
        $im = [regex]::Match($head, 'INCOMPLETE:.*?(?:\.(?:\s|$)|$)')
        if ($im.Success) { $inc = $true; $incWhy = ConvertTo-HordeNightlyText $im.Value.Trim() }
    }
    return [pscustomobject]@{ date = $Date; status = $status; missed = ($status -cne "RAN"); detail = (ConvertTo-HordeNightlyText $detail); incomplete = $inc; incompleteWhy = $incWhy; rebootAt = $rebootAt; retried = $retried }
}

function Get-HordeNightlyWatchStreak {
    # How many nights in a row, newest first, were missed: the count of leading verdicts that are missed.
    param([object[]]$Verdicts = @())
    $n = 0
    foreach ($v in @($Verdicts)) { if (-not $v.missed) { break }; $n++ }
    return $n
}

function Read-HordeNightlyWatchState {
    # The watcher's own memory from its file text: { problem; signature; delivered; streak; noteDate }. Missing, empty or
    # corrupt text is the empty state, never an error and never a reason to stay quiet (a lost memory means one more
    # alarm, not none).
    param([string]$Text = "")
    $s = @{ problem = $false; signature = ""; delivered = $false; streak = 0; noteDate = "" }
    if ("" + $Text -eq "") { return $s }
    try {
        $o = ConvertFrom-HordeJson $Text
        if ($o.PSObject.Properties["problem"]) { $s.problem = [bool]$o.problem }
        if ($o.PSObject.Properties["signature"]) { $s.signature = "" + $o.signature }
        if ($o.PSObject.Properties["delivered"]) { $s.delivered = [bool]$o.delivered }
        if ($o.PSObject.Properties["streak"]) { $s.streak = [int]$o.streak }
        if ($o.PSObject.Properties["noteDate"]) { $s.noteDate = "" + $o.noteDate }
    } catch { return @{ problem = $false; signature = ""; delivered = $false; streak = 0; noteDate = "" } }
    return $s
}

function Get-HordeNightlyWatchDecision {
    # What this morning does. kind: "alarm" (a missed night or a task finding: a person must hear), "recovered" (it was
    # broken and now ran: said once), "note" (RAN but INCOMPLETE: M only, not a miss), "duplicate" (the same alarm,
    # note or recovery already got through this morning: not sent again) or "quiet". The signature holds the date and the
    # streak, so a still-broken night alarms again each morning, and the same morning only once.
    param($Verdict, [int]$Streak = 0, [string[]]$TaskFindings = @(), $State = $null)
    if ($null -eq $State) { $State = Read-HordeNightlyWatchState }
    $findings = @($TaskFindings | Where-Object { "" + $_ -ne "" })
    $problem = ($Verdict.missed -or $findings.Count -gt 0)
    $sig = ""; $kind = "quiet"
    if ($problem) {
        $sig = "alarm|" + $Verdict.date + "|" + $Verdict.status + "|" + $Streak + "|" + ($findings -join "/")
        $kind = "alarm"
    }
    elseif ($State.problem) { $sig = "recovered|" + $Verdict.date; $kind = "recovered" }
    elseif ($Verdict.incomplete) { $sig = "note|" + $Verdict.date; $kind = "note" }
    if ($kind -cne "quiet" -and $State.signature -ceq $sig -and $State.delivered) { $kind = "duplicate" }
    return [pscustomobject]@{ kind = $kind; signature = $sig; problem = $problem; streak = $Streak; taskFindings = @($findings) }
}

function Update-HordeNightlyWatchState {
    # The state to save after a morning: -Delivered is whether any channel got the message through. An alarm that got
    # through stays remembered (the same morning does not repeat it); one that did not is sent again at the next run. A
    # recovery that did not get through keeps the problem flag, so the next morning says it. Quiet and duplicate change nothing.
    param($Decision, $Verdict, $State, [bool]$Delivered = $false)
    $s = @{ problem = [bool]$State.problem; signature = "" + $State.signature; delivered = [bool]$State.delivered; streak = [int]$State.streak; noteDate = "" + $State.noteDate }
    if ($Decision.kind -ceq "alarm") { $s.problem = $true; $s.signature = $Decision.signature; $s.delivered = $Delivered; $s.streak = [int]$Decision.streak }
    elseif ($Decision.kind -ceq "recovered") {
        $s.signature = $Decision.signature; $s.delivered = $Delivered
        if ($Delivered) { $s.problem = $false; $s.streak = 0 }
    }
    elseif ($Decision.kind -ceq "note") { $s.signature = $Decision.signature; $s.delivered = $Delivered; $s.noteDate = $Verdict.date }
    return $s
}

function Format-HordeNightlyWatchMessage {
    # The two texts of a morning: .m for M (several lines) and .founder for the phone (one plain line, "" when the
    # founder is not told: a note, or nothing). -Prior is the streak that was broken, said in a recovery. -Lookback is how
    # far back nights were counted. Every line is ASCII with no double quote, semicolon or angle bracket.
    param($Decision, $Verdict, [int]$Prior = 0, [int]$Lookback = 14, [string]$Evidence = "")
    $lines = @(); $phone = ""
    $date = $Verdict.date
    $row = ""
    if ($Decision.streak -gt 1) { $row = "That is " + $Decision.streak + " nights in a row" + $(if ($Decision.streak -ge $Lookback) { " or more (counted back " + $Lookback + " nights)" } else { "" }) + "." }
    $tasks = @($Decision.taskFindings)
    if ($Decision.kind -ceq "alarm") {
        if ($Verdict.missed) {
            $lines += ("NIGHTLY WATCH " + $date + ": MISSED, " + $Verdict.status + ". " + $Verdict.detail + ".")
            if ($row -ne "") { $lines += $row }
            # What really happened differs by status (T-0397): NOT TOLD ran and only the report failed, NOT REPORTED and
            # FAILED started, so "did not run" would be false for those three.
            $said = switch ($Verdict.status) {
                "NOT TOLD" { "Nightly tests ran on the night of " + $date + ", but the report did not reach M." }
                "TOO FEW" { "Nightly tests on the night of " + $date + " ran too few tests to count as a pass." }
                "NOT REPORTED" { $(if ($Verdict.PSObject.Properties["rebootAt"] -and "" + $Verdict.rebootAt -ne "") { "Nightly tests started on the night of " + $date + " but the PC restarted at " + $Verdict.rebootAt + " and stopped them." } else { "Nightly tests started on the night of " + $date + " but did not finish." }) }
                "FAILED" { "Nightly tests started on the night of " + $date + " but failed." }
                "REFUSED" { "Nightly tests did not run for the night of " + $date + ": they were started outside their allowed hours." }
                "BUSY" { "Nightly tests did not run for the night of " + $date + ": an earlier run was still in the way." }
                default { "Nightly tests did not run for the night of " + $date + "." }
            }
            $phone = $said + $(if ($row -ne "") { " " + $row } else { "" })
            if ($tasks.Count -gt 0) { $phone += " The task also looks wrong: " + $tasks[0] + "." }
        } else {
            $lines += ("NIGHTLY WATCH " + $date + ": the night ran, but the scheduled task looks wrong.")
            $phone = "The nightly tests ran for " + $date + ", but their scheduled task looks wrong: " + $tasks[0] + "."
        }
        if ($Verdict.missed -and $Verdict.PSObject.Properties["retried"] -and $Verdict.retried) { $phone += " A retry after the restart was made." }
        $phone += " Details are with M."
        foreach ($f in $tasks) { $lines += ("TASK: " + $f + ".") }
    }
    elseif ($Decision.kind -ceq "recovered") {
        $lines += ("NIGHTLY WATCH " + $date + ": RECOVERED, the night ran and its report was sent" + $(if ($Prior -gt 0) { " (it had missed " + $Prior + " nights in a row)" } else { "" }) + ".")
        $phone = "The nightly tests ran again for " + $date + $(if ($Prior -gt 0) { " after " + $Prior + " missed nights" } else { "" }) + "."
    }
    elseif ($Decision.kind -ceq "note") { $lines += ("NIGHTLY WATCH " + $date + ": the night ran.") }
    if ($Verdict.incomplete -and $Decision.kind -cne "duplicate" -and $Decision.kind -cne "quiet") { $lines += ("NOTE for M only, not a miss: the night ran but was headed " + $Verdict.incompleteWhy) }
    $lines += "The watcher only says whether a run happened and was reported. It does not say the run was right."
    if ($Evidence -ne "") { $lines += ("Evidence: " + $Evidence) }
    $m = (@($lines | ForEach-Object { ConvertTo-HordeNightlyText $_ }) -join "`n")
    $p = ConvertTo-HordeNightlyText $phone
    if ($p.Length -gt 260) { $p = $p.Substring(0, 257) + "..." }
    return [pscustomobject]@{ m = $m; founder = $p }
}

function Invoke-HordeNightlyWatchSend {
    # Run every channel, one after the other, whatever the earlier ones did: a channel is { name; send } where send is a
    # scriptblock taking the results so far (an ordered table name -> $true or $false) and returning $true when it got
    # through. A throw is a failure. { results; attempted; ok; allFailed } - allFailed only when something was
    # attempted and nothing got through.
    param([object[]]$Channels = @(), [scriptblock]$Say = { param($l) })
    $results = [ordered]@{}
    foreach ($ch in @($Channels)) {
        $ok = $false
        try { $ok = ((& $ch.send $results) -eq $true) } catch { & $Say ("channel " + $ch.name + " threw: " + $_.Exception.Message) }
        $results[$ch.name] = $ok
        & $Say ("channel " + $ch.name + ": " + $(if ($ok) { "sent" } else { "NOT sent" }))
    }
    $okCount = @($results.Values | Where-Object { $_ -eq $true }).Count
    return [pscustomobject]@{ results = $results; attempted = $results.Count; ok = $okCount; allFailed = ($results.Count -gt 0 -and $okCount -eq 0) }
}
