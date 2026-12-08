# DOES THE NIGHT SAY RIGHT WHAT IT TESTED: THE postmerge-net COMMIT STATUS, ITS TOKEN, ITS POST AND WHAT IT NEVER SAYS? T-0562.
#
# The automated release gate reads one GitHub commit status per tested sha. core/NightlyNet.ps1 decides it
# (Get-HordeNightlyCommitStatus), finds the token (Read-HordeNightlyStatusToken) and posts it (Send-HordeNightlyCommit
# Status, Publish-HordeNightlyCommitStatuses); every sender here is a stand-in, so this suite never reaches GitHub. The
# real tool, driven through a night with a stand-in sender script, is in test/test-nightly-net.ps1 ("T-0562").

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
Set-StrictMode -Version Latest
. (Join-Path $root "core\NightlyNet.ps1")

Write-Host ""
Write-Host "--- T-0562: the commit status the night posts on each tested sha: success, failure or error ---" -ForegroundColor Cyan
function StRow {
    param([string[]]$Newly = @(), [string[]]$Still = @(), [string[]]$NewRed = @(), [string[]]$Skipped = @(), [string[]]$Hung = @(), [string[]]$Accepted = @(), [string[]]$SelfSkipped = @(), [string[]]$SkipWasRed = @(),
        [int]$Run = 484, [int]$Unrun = 0, [string]$Incomplete = "", [string]$Guards = "green", $Culprits = @(), [int]$Unchecked = 0, [string]$LastTip = "x", [string[]]$SkipWasGreen = @(), [string[]]$SkippedWasRed = @(), [bool]$Dropped = $false)
    $acc = @{}
    foreach ($a in $Accepted) { $acc[$a] = [pscustomobject]@{ by = "C"; at = "2026-12-01"; task = "T-0001"; reason = "known" } }
    return [pscustomobject]@{ repo = "Own/Rep"; tip = "0123456789abcdef0123456789abcdef01234567"; lastTip = $LastTip; merges = @(); uncheckedMerges = $Unchecked; acceptedDropped = $Dropped; seededAt = "2026-11-30"; guards = [pscustomobject]@{ state = $Guards; text = "" }
        suiteCount = $Run; unrunCount = $Unrun; incomplete = $Incomplete; culprits = @($Culprits); notes = @(); skipReasons = @{}; pending = @(); acceptedReds = $acc; baselineSet = $false
        compare = [pscustomobject]@{ newlyRed = @($Newly); stillRed = @($Still); newRed = @($NewRed); fixed = @(); unrun = @(); hung = @($Hung); skipped = @($Skipped); selfSkipped = @($SelfSkipped); skipWasRed = @($SkipWasRed); skipWasGreen = @($SkipWasGreen); skippedWasRed = @($SkippedWasRed) } }
}
$stRep = "2026-12-02.txt"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Still @("a", "b", "c") -Accepted @("a", "b", "c")) -ReportName $stRep
Check ($s.state -ceq "success") ("complete night, nothing newly red, three KNOWN still red: success (" + $s.state + ")")
Check ($s.description -ceq "night 2026-12-02: 484 run, 0 newly red, 3 still red; report 2026-12-02.txt") ("the description names the counts and the report file (" + $s.description + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow) -ReportName $stRep).state -ceq "success") "complete and clean: success"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Skipped @("s1", "s2", "s3")) -ReportName $stRep).state -ceq "success") "units skipped because the night lacks their need do not count against it: success"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1")) -ReportName $stRep
Check ($s.state -ceq "failure" -and $s.description -like "*1 newly red*") ("one newly red: failure (" + $s.state + ")")
$flaky = @([pscustomobject]@{ unit = "u1"; state = "flaky"; sha = ""; merge = $null; runs = 1; between = @("", "") })
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1") -Culprits $flaky) -ReportName $stRep).state -ceq "failure") "a newly red the bisect calls flaky is still a failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Culprits $flaky) -ReportName $stRep).state -ceq "failure") "a flaky culprit alone (row inconsistent) is still a failure, never a success"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -NewRed @("n1")) -ReportName $stRep).state -ceq "failure") "a red unit with no verdict last night is red now: failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "RED") -ReportName $stRep).state -ceq "failure") "the repo-wide guards RED: failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "no repo-wide guard for this repo") -ReportName $stRep).state -ceq "success") "a repo with no guards (pytest) is not penalised for it"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "could not run") -ReportName $stRep).state -ceq "error") "guards that could not run: error"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Run 400 -Unrun 84) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*84 not run*") ("units unrun, nothing newly red: error (" + $s.state + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -Incomplete "the night ran out before every unit ran") -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*incomplete*") ("an incomplete night: error (" + $s.state + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Hung @("h1")) -ReportName $stRep).state -ceq "error") "a unit that hung is unproven: error"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1") -Unrun 5 -Incomplete "x") -ReportName $stRep).state -ceq "failure") "newly red beats incomplete: failure, the red is the news"

# 1. KNOWN still-red, not any still-red (review of PR 530). Without it a unit red at sha X gave failure on night N, then "still red" on night N+1
# and success for X, and GitHub keeps only the latest status of a sha.
$s = Get-HordeNightlyCommitStatus -Row (StRow -Still @("a", "b") -Accepted @("a")) -ReportName $stRep
Check ($s.state -ceq "failure" -and $s.description -like "*1 unaccepted*") ("a still-red unit that is not accepted: failure (" + $s.state + ", " + $s.description + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Still @("a") -Accepted @("zzz")) -ReportName $stRep).state -ceq "failure") "an accepted unit that is not red tonight accepts nothing else"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Newly @("a") -Accepted @("a")) -ReportName $stRep).state -ceq "failure") "a newly red unit is a failure even when its name is in the accepted set"

function Try-Status {
    # The status, or a row that says it threw: a throw in the decision must read as a failed check.
    param($Row, [string]$Name, [int]$Floor = 0)
    try { return (Get-HordeNightlyCommitStatus -Row $Row -ReportName $Name -CoverageFloorPercent $Floor) }
    catch { return [pscustomobject]@{ state = "threw"; description = ("" + $_.Exception.Message) } }
}
function SimNight {
    # One night as the tool runs it: compare, acceptance, the row, the status, the state to save. -Units are tonight's verdicts.
    param($State, [hashtable]$Verdicts, [string]$Date = "2026-12-02")
    $cmp = Compare-HordeNightlyVerdicts -Now $Verdicts -Last $State.units
    $stored = $null; if ($State.ContainsKey("acceptedReds")) { $stored = $State.acceptedReds }
    $ac = Get-HordeNightlyAcceptance -Stored $stored -Compare $cmp -Date $Date
    $row = StRow
    $row.compare = $cmp; $row.acceptedReds = $ac.accepted; $row.baselineSet = $ac.baselineSet; $row.suiteCount = $Verdicts.Count
    $st = Get-HordeNightlyCommitStatus -Row $row -ReportName ($Date + ".txt")
    $next = Update-HordeNightlyState -State $State -Verdicts $Verdicts -Kind "horde" -Tip "t" -Complete $true -Told $true -Date $Date -AcceptedReds $ac.accepted
    return [pscustomobject]@{ status = $st; state = $next; accepted = $ac }
}
$st0 = @{ lastTip = "a"; units = @{ "u" = "green"; "k" = "red" }; pending = @(); acceptedReds = @{ "k" = [pscustomobject]@{ by = "C"; at = "2026-11-30"; task = "T-0002"; reason = "known" } } }
$n1 = SimNight -State $st0 -Verdicts @{ "u" = "red"; "k" = "red" } -Date "2026-12-02"
Check ($n1.status.state -ceq "failure") "night N: u turns red: failure"
$n2 = SimNight -State $n1.state -Verdicts @{ "u" = "red"; "k" = "red" } -Date "2026-12-03"
Check ($n2.status.state -ceq "failure") ("night N+1: u is only still red, but it was never accepted: still failure (" + $n2.status.state + ")")
Check (@($n2.state.acceptedReds.Keys).Count -eq 1 -and $n2.state.acceptedReds.ContainsKey("k") -and -not $n2.state.acceptedReds.ContainsKey("u")) "and nothing put u into the accepted set by itself"
$n3 = SimNight -State $n2.state -Verdicts @{ "u" = "green"; "k" = "red" } -Date "2026-12-04"
Check ($n3.status.state -ceq "success") "night N+2: u is fixed, only the accepted k is red: success"
$n4 = SimNight -State $n3.state -Verdicts @{ "u" = "green"; "k" = "green" } -Date "2026-12-05"
Check (@($n4.state.acceptedReds.Keys).Count -eq 0) "k goes green: it leaves the accepted set"
$n5 = SimNight -State $n4.state -Verdicts @{ "u" = "green"; "k" = "red" } -Date "2026-12-06"
$n6 = SimNight -State $n5.state -Verdicts @{ "u" = "green"; "k" = "red" } -Date "2026-12-07"
Check ($n5.status.state -ceq "failure" -and $n6.status.state -ceq "failure") "k red again is newly red, then still red, and never comes back as accepted on its own"
$nR = SimNight -State @{ lastTip = "a"; units = @{ "k" = "red" }; pending = @(); acceptedReds = @{ "k" = $st0.acceptedReds["k"] } } -Verdicts @{ "k" = "skip" }
Check ($nR.state.acceptedReds.ContainsKey("k")) "a unit that only skipped tonight (red last night) stays accepted: the skip says nothing"
$nU = SimNight -State @{ lastTip = "a"; units = @{ "k" = "red" }; pending = @(); acceptedReds = @{ "k" = $st0.acceptedReds["k"] } } -Verdicts @{ "other" = "green" }
Check ($nU.state.acceptedReds.ContainsKey("k")) "a unit that did not run tonight stays accepted"

# Bootstrap: the field is absent (the first night after deploy), so tonight's still-red units (red tonight AND last night) seed it.
$cmpB = [pscustomobject]@{ newlyRed = @("n"); stillRed = @("a", "b"); newRed = @("w"); fixed = @(); unrun = @(); hung = @(); skipped = @(); selfSkipped = @(); skipWasRed = @() }
$ac = Get-HordeNightlyAcceptance -Stored $null -Compare $cmpB -Date "2026-12-02"
Check ($ac.baselineSet -eq $true -and @($ac.accepted.Keys).Count -eq 2 -and $ac.accepted.ContainsKey("a") -and $ac.accepted.ContainsKey("b")) "no field yet: the baseline is tonight's still-red units, and says it was set"
Check (-not $ac.accepted.ContainsKey("n") -and -not $ac.accepted.ContainsKey("w")) "a newly red unit and a red with no verdict last night are not seeded"
Check ($ac.accepted["a"].by -ceq "seed" -and $ac.accepted["a"].at -ceq "2026-12-02" -and $ac.accepted["a"].reason -ceq "first night baseline") "a seeded entry says by seed, the seed night's date and reason first night baseline"
$ac2 = Get-HordeNightlyAcceptance -Stored @{ "a" = $ac.accepted["a"] } -Compare $cmpB -Date "2026-12-03"
Check ($ac2.baselineSet -eq $false -and @($ac2.accepted.Keys).Count -eq 1 -and -not $ac2.accepted.ContainsKey("b")) "a field already there is never seeded again, and tonight's other still-red unit is not added"
$ac3 = Get-HordeNightlyAcceptance -Stored @{} -Compare $cmpB -Date "2026-12-03"
Check ($ac3.baselineSet -eq $false -and @($ac3.accepted.Keys).Count -eq 0) "an empty field is still a field: nothing is seeded"
# 3. THE SEED HAPPENS ONCE PER REPO (review 2). A marker beside state.json says it did; a set that is missing AFTERWARDS (a hand edit, an older writer) is
# EMPTY, said in the report, and never seeded again: re-seeding would accept every red of the day as known.
$acD = Get-HordeNightlyAcceptance -Stored $null -Compare $cmpB -Date "2026-12-03" -SeededAt "2026-12-02"
Check ($acD.baselineSet -eq $false -and $acD.dropped -eq $true -and @($acD.accepted.Keys).Count -eq 0) "a missing set after the seed is EMPTY, flagged dropped, and not seeded again"
$acN = Get-HordeNightlyAcceptance -Stored $null -Compare $cmpB -Date "2026-12-03" -SeededAt ""
Check ($acN.baselineSet -eq $true -and $acN.dropped -eq $false) "no marker and no set: the seed is owed"
$acP = Get-HordeNightlyAcceptance -Stored @{ "a" = $ac.accepted["a"] } -Compare $cmpB -Date "2026-12-03" -SeededAt "2026-12-02"
Check ($acP.baselineSet -eq $false -and $acP.dropped -eq $false -and @($acP.accepted.Keys).Count -eq 1) "a set that is there is used as it is"
$mkDir = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-marker-" + [guid]::NewGuid().ToString("N"))
try {
    [void][System.IO.Directory]::CreateDirectory($mkDir)
    $mkState = Join-Path $mkDir "state.json"
    Check ((Read-HordeNightlySeedMarker -StatePath $mkState) -ceq "") "no marker: not seeded"
    Write-HordeNightlySeedMarker -StatePath $mkState -Date "2026-12-02"
    Check ((Read-HordeNightlySeedMarker -StatePath $mkState) -ceq "2026-12-02") "the marker says when the seed was made"
    Write-HordeNightlySeedMarker -StatePath $mkState -Date "2026-12-09"
    Check ((Read-HordeNightlySeedMarker -StatePath $mkState) -ceq "2026-12-02") "a second write never moves it: the seed happened once"
    [System.IO.File]::WriteAllText($mkState + ".seeded", "  `r`n")
    Check ((Read-HordeNightlySeedMarker -StatePath $mkState) -cne "") "a marker that is there but empty still counts as seeded"
    Check (-not (Test-Path -LiteralPath ($mkState + ".seeded.tmp"))) "and no half-written marker is left"
} finally { Remove-Item -LiteralPath $mkDir -Recurse -Force -ErrorAction SilentlyContinue }
$rptD = New-HordeNightlyReport -Date "2026-12-03" -Repos @((StRow -Dropped $true -Still @("a"))) -StatusLines @()
Check ($rptD -like "*accepted-reds set is missing*seeded on 2026-11-30*EMPTY*never seeded again*") ("the report says a dropped set was treated as empty (" + (@($rptD -split "`n" | Where-Object { $_ -like "*accepted*" }) -join " | ") + ")")
$stBase = @{ lastTip = "a"; units = @{ "a" = "red"; "b" = "red" }; pending = @() }
$nB = SimNight -State $stBase -Verdicts @{ "a" = "red"; "b" = "red"; "c" = "green" }
Check ($nB.status.state -ceq "success" -and $nB.accepted.baselineSet -eq $true) "the first night after deploy: the still-red units are the baseline and the status is success"
Check (@($nB.state.acceptedReds.Keys).Count -eq 2 -and $nB.state.acceptedReds["a"].by -ceq "seed") "and the saved state carries the seeded entries"

# 2. Nothing ran, or the coverage floor names the repo: error, never success.
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Run 0 -Unrun 0) -ReportName $stRep).state -ceq "error") "a repo where nothing ran (run count 0): error"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Run 0 -Unrun 0) -ReportName $stRep -CoverageFloorPercent 90).state -ceq "error") "and with a coverage floor too"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Run 80) -ReportName $stRep -CoverageFloorPercent 90).state -ceq "success") "a complete night over the floor is still success"

# 3. A malformed row fails closed: each required field, missing, is an error.
foreach ($miss in @("compare", "compare.newlyRed", "compare.stillRed", "compare.hung", "unrunCount", "incomplete", "guards", "guards.state", "suiteCount", "acceptedReds")) {
    $r = StRow
    if ($miss -like "compare.*") { $r.compare.PSObject.Properties.Remove($miss.Substring(8)) }
    elseif ($miss -like "guards.*") { $r.guards.PSObject.Properties.Remove($miss.Substring(7)) }
    else { $r.PSObject.Properties.Remove($miss) }
    $s = Try-Status -Row $r -Name $stRep
    Check ($s.state -ceq "error" -and $s.description -like "*malformed*") ("a row with no " + $miss + " is an error (" + $s.state + ", " + $s.description + ")")
}
Check ((Try-Status -Row (StRow -Guards "") -Name $stRep).state -ceq "error") "an empty guards state is bad: error"
Check ((Try-Status -Row $null -Name $stRep).state -ceq "error") "no row at all: error"
$r = StRow; $r.unrunCount = "many"
Check ((Try-Status -Row $r -Name $stRep).state -ceq "error") "an unrun count that is not a number: error"
$r = StRow -Newly @("u"); $r.PSObject.Properties.Remove("guards")
Check ((Try-Status -Row $r -Name $stRep).state -ceq "failure") "a malformed row that also has a newly red unit is still a failure: the red is the news"

# 5. Guards: "nothing owed" is only rightly nothing when every merge of the night's range is in the guards-checked record. The guards are per merge,
# not per tip: a guard run by day at idle clears the merges it covered (so those are fine), a merge nobody checked is not, and a range that is
# not known (lastTip blanked: the first night or a rewritten history) cannot be vouched for.
$s = Get-HordeNightlyCommitStatus -Row (StRow -Guards "nothing owed" -Unchecked 3) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*owed nothing*3 merges unchecked*") ("guards say nothing owed but 3 merges are in no checked record: error (" + $s.state + ", " + $s.description + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "nothing owed" -Unchecked 0) -ReportName $stRep).state -ceq "success") "nothing owed and every merge of the range checked (a day run cleared them): success"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Guards "nothing owed" -LastTip "") -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*merge range unknown*") ("nothing owed with no last tip, so no known range: error (" + $s.description + ")")
$r = StRow -Guards "nothing owed"; $r.PSObject.Properties.Remove("uncheckedMerges")
Check ((Try-Status -Row $r -Name $stRep).state -ceq "error") "nothing owed and the unchecked count not known: error"
$r = StRow -Guards "nothing owed"; $r.uncheckedMerges = $null
Check ((Try-Status -Row $r -Name $stRep).state -ceq "error") "an unchecked count that is null: error"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "green" -Unchecked 3 -LastTip "") -ReportName $stRep).state -ceq "success") "guards that ran and are green are not judged by the checked record"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "nothing owed" -Unchecked 3 -Newly @("u")) -ReportName $stRep).state -ceq "failure") "a red unit still beats the nothing-owed error"
$cs5 = Read-HordeNightlyCheckedShas -Text ('{"repo":"y/h","mergeSha":"' + ("a" * 40) + '","result":"green"}' + "`n" + 'not json' + "`n" + '{"repo":"y/h","mergeSha":"zz"}' + "`n" + '{"repo":"y/h","mergeSha":"' + ("b" * 40) + '","result":"given-up"}')
Check ($cs5.ContainsKey("a" * 40) -and $cs5.ContainsKey("b" * 40) -and $cs5.Count -eq 2) "the checked record: a line with a mergeSha clears that merge whatever its result says, a damaged line or a bad sha clears nothing"
Check ((Get-HordeNightlyUncheckedMergeCount -Merges @([pscustomobject]@{ sha = ("a" * 40) }, [pscustomobject]@{ sha = ("c" * 40) }, [pscustomobject]@{ sha = ("b" * 40) }) -Checked $cs5) -eq 1) "unchecked merges are those of the range with no entry in the record"
Check ((Get-HordeNightlyUncheckedMergeCount -Merges @() -Checked $cs5) -eq 0) "no merge in the range: none unchecked"
Check ((Get-HordeNightlyUncheckedMergeCount -Merges @([pscustomobject]@{ sha = ("A" * 40) }) -Checked $cs5) -eq 1) "a sha is compared exactly, not by case"
$a = Get-HordeNightlyGuardsAnswer -ProcessExit 0 -Lines @('{"exit":0,"walkStopped":0,"date":"2026-12-02","repos":[]}')
Check ($a.code -eq 0 -and $a.state -ceq "nothing owed") ("the wrapper's answer for no repos owed is its own state (" + $a.state + ")")
$a = Get-HordeNightlyGuardsAnswer -ProcessExit 0 -Lines @('{"exit":0,"walkStopped":0,"date":"2026-12-02","repos":[{"repo":"yedpool/horde","status":"green","merges":3,"checked":3,"skipped":[],"reds":[],"report":"x","why":""}]}')
Check ($a.code -eq 0 -and $a.state -ceq "green") "a repo checked and green stays green"
$a = Get-HordeNightlyGuardsAnswer -ProcessExit 0 -Lines @('{"exit":0}')
Check ($a.state -ceq "green") "a line with no repos field is not read as nothing owed"
$g = Get-HordeNightlyGuardsOutputState -Code 0 -Output "stand-in horde`nguards-wrap: nothing owed"
Check ($g.state -ceq "nothing owed") "the wrapper's last line nothing owed gives that state"
$g = Get-HordeNightlyGuardsOutputState -Code 0 -Output "guards-wrap: green"
Check ($g.state -ceq "green") "its last line green gives green"
$g = Get-HordeNightlyGuardsOutputState -Code 0 -Output "something nothing owed in a report line`nguards-wrap: green"
Check ($g.state -ceq "green") "a report line that says nothing owed is not the wrapper's state line"
$g = Get-HordeNightlyGuardsOutputState -Code 1 -Output "guards-wrap: nothing owed"
Check ($g.state -ceq "RED") "an exit of 1 is red whatever the text says"

# The stored set is kept when the caller does not hand one in; the guards state line is the LAST wrapper line; nothing owed is no guard failure.
$stK = @{ lastTip = "a"; units = @{ "k" = "red" }; pending = @(); acceptedReds = @{ "k" = $st0.acceptedReds["k"] } }
$nk = Update-HordeNightlyState -State $stK -Verdicts @{ "k" = "red" } -Kind "horde" -Tip "t" -Complete $true -Told $true -Date "2026-12-02"
Check ($nk.acceptedReds.ContainsKey("k")) "a caller that passes no set keeps the state's own: nothing is dropped by omission"
$g = Get-HordeNightlyGuardsOutputState -Code 0 -Output "guards-wrap: nothing owed`nsome line the wrapper printed later"
Check ($g.state -ceq "nothing owed") "the wrapper's own state line is found whatever follows it"
$covRow = StRow -Guards "nothing owed"
Check (@(Get-HordeNightlyCoverageFindings -Repos @($covRow) -FloorPercent 90).Count -eq 0) "the coverage floor does not read nothing owed as guards that did not run"
$hl = Get-HordeNightlyHeadlineStatus -Repos @((StRow -Guards "nothing owed" -Unchecked 2)) -CoverageFloorPercent 0
Check ($hl -like "INCOMPLETE*guards could not run or did not run*") ("the report headline calls nothing owed with unchecked merges incomplete (" + $hl + ")")
$hl = Get-HordeNightlyHeadlineStatus -Repos @((StRow -Guards "nothing owed" -Unchecked 0)) -CoverageFloorPercent 0
Check ($hl -like "COMPLETE*") ("and nothing owed with no merge in the range complete (" + $hl + ")")
$st1 = @{ lastTip = "a"; units = @{ "a|ps51" = "red"; "g|ps51" = "green" }; pending = @(); acceptedReds = @{ "s|ps51" = [pscustomobject]@{ by = "seed"; at = "2026-12-01"; task = ""; reason = "first night baseline" } } }
$okAt = "2026-12-03T14:05:00Z"
$ar = Add-HordeNightlyAcceptedRed -State $st1 -Unit "a|ps51" -Task "T-0562" -By "U" -Reason "known" -At $okAt
Check ($ar.ok -and $ar.state.acceptedReds["a|ps51"].task -ceq "T-0562" -and $ar.state.acceptedReds.ContainsKey("s|ps51") -and -not $st1.acceptedReds.ContainsKey("a|ps51")) "the accept function adds a copy with the record and leaves the state it was given alone"
Check (-not (Add-HordeNightlyAcceptedRed -State $st1 -Unit "a|ps51" -Task "T-0562" -By "U" -Reason "known" -At "yesterday").ok) "a time that is not UTC ISO is refused"
Check (-not (Add-HordeNightlyAcceptedRed -State $st1 -Unit "a|ps51" -Task "T-1" -By "U" -Reason "known" -At $okAt).ok) "a task that is not T-NNNN is refused"
Check (-not (Add-HordeNightlyAcceptedRed -State $st1 -Unit "a|ps51" -Task "T-0562" -By "U" -Reason "" -At $okAt).ok) "an empty reason is refused"
Check (-not (Add-HordeNightlyAcceptedRed -State $st1 -Unit "g|ps51" -Task "T-0562" -By "U" -Reason "known" -At $okAt).ok) "a green unit is refused"
$longId = "pytest-node|tests/test_" + ("x" * 400) + ".py::test_caf" + [string][char]0xE9
$st2 = @{ lastTip = "a"; units = @{ $longId = "red"; "Node|MixedCase" = "red" }; pending = @(); acceptedReds = @{} }
$arL = Add-HordeNightlyAcceptedRed -State $st2 -Unit $longId -Task "T-0562" -By "U" -Reason "known" -At $okAt
Check ($arL.ok -and $arL.state.acceptedReds.ContainsKey($longId)) "a pytest node id of over 300 characters and with a non-ASCII letter is accepted: any exact key of the saved verdicts"
$arC = Add-HordeNightlyAcceptedRed -State $st2 -Unit "node|mixedcase" -Task "T-0562" -By "U" -Reason "known" -At $okAt
Check (-not $arC.ok -and $arC.why -like "*differs only in case*Node|MixedCase*") ("an id that differs only in case is refused, and the message names the exact one (" + $arC.why + ")")
$arE = Add-HordeNightlyAcceptedRed -State $st2 -Unit "Node|MixedCase" -Task "T-0562" -By "U" -Reason "known" -At $okAt
Check ($arE.ok -and @($arE.state.acceptedReds.Keys | Where-Object { $_ -ceq "Node|MixedCase" }).Count -eq 1) "the exact id is accepted and stored with the casing of the saved verdicts"
Check (-not (Add-HordeNightlyAcceptedRed -State $st2 -Unit "" -Task "T-0562" -By "U" -Reason "known" -At $okAt).ok) "an empty unit id is refused"

# 1 and 2. A unit that did not give a verdict tonight but had one: its red or green is unverified, so the night is an error. A self-skip (exit 3) is not a unit
# that ran, so it is not in the run count either; one that skipped itself both nights (a rule-9 ps51-only suite under pwsh 7) is fine, and counted.
$cs = Compare-HordeNightlyVerdicts -Now @{ "a" = "skip"; "b" = "skip"; "c" = "green"; "d" = "skip"; "e" = "skipped"; "f" = "skipped"; "g" = "skipped" } -Last @{ "a" = "red"; "b" = "green"; "c" = "green"; "d" = "skip"; "e" = "red"; "f" = "green"; "g" = "skip" }
Check (@($cs.selfSkipped).Count -eq 3 -and @($cs.skipWasRed).Count -eq 1 -and @($cs.skipWasRed)[0] -ceq "a" -and @($cs.skipWasGreen).Count -eq 1 -and @($cs.skipWasGreen)[0] -ceq "b") "the compare lists the self-skipped units and which were red or green last night"
Check (@($cs.skipped).Count -eq 3 -and @($cs.skippedWasRed).Count -eq 1 -and @($cs.skippedWasRed)[0] -ceq "e") "and the units skipped for a need, and which of them were red last night"
Check ((Get-HordeNightlyRunCount -Verdicts @{ "a" = "green"; "b" = "red"; "c" = "skip"; "d" = "skipped"; "e" = "unrun"; "f" = "skip" }) -eq 2) "a self-skip is not a unit that ran: the run count is the green and the red only"
$s = Get-HordeNightlyCommitStatus -Row (StRow -SelfSkipped @("a") -SkipWasRed @("a")) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*1 self-skipped*") ("a self-skipped unit that was red last night: error, counted (" + $s.state + ", " + $s.description + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -SelfSkipped @("b") -SkipWasGreen @("b")) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*1 self-skipped*" -and $s.description -like "*lost*") ("a self-skipped unit that was green last night: error too, it ran then and does not now (" + $s.description + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -SelfSkipped @("c", "d")) -ReportName $stRep
Check ($s.state -ceq "success" -and $s.description -like "*2 self-skipped*") ("units that skipped themselves both nights: success, counted (" + $s.description + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -Skipped @("e") -SkippedWasRed @("e")) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*skipped for a need*red*") ("a unit skipped for a missing need that was red last night: error, its stored red rides on unverified (" + $s.description + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -Skipped @("e", "f") -SkippedWasRed @()) -ReportName $stRep
Check ($s.state -ceq "success") "units skipped for a need that were not red: success"

# 8. The description: the report name is always kept, the counts are what is cut.
$many = StRow -Newly (1..9 | ForEach-Object { "u" + $_ }) -Still (1..400 | ForEach-Object { "s" + $_ }) -Run 123456789 -Unrun 987654321 -Incomplete "x" -Hung @("h") -Guards "RED" -SelfSkipped @("q") -SkipWasRed @("q") -Merges 5
$s = Get-HordeNightlyCommitStatus -Row $many -ReportName $stRep
Check ($s.description.Length -le 140 -and $s.description -clike "*; report 2026-12-02.txt") ("a long description keeps its report name (" + $s.description.Length + ": " + $s.description + ")")
Check ($s.description -cmatch '^[\x20-\x7E]*$') "and is plain ASCII"
$s = Get-HordeNightlyCommitStatus -Row $many -ReportName "2026-12-02-REFUSED-AND-RETRIED-AGAIN.txt"
Check ($s.description.Length -le 140 -and $s.description -clike "*; report 2026-12-02-REFUSED-AND-RETRIED-AGAIN.txt") "a longer report name is kept whole too"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u")) -ReportName ("2026-12-02" + [string][char]0xE9 + "x" * 200 + ".txt")
Check ($s.description.Length -le 140 -and $s.description -cmatch '^[\x20-\x7E]*$') ("an absurd report name is still cut to 140 characters of ASCII (" + $s.description.Length + ")")

$stPlant = "PLANTED-STATUS-TOKEN-7f3a9c"
$stDir = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-status-" + [guid]::NewGuid().ToString("N"))
try {
    [void][System.IO.Directory]::CreateDirectory($stDir)
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "") "no token file: no token"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), ("  GENERIC-TOKEN-1`r`n"))
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "GENERIC-TOKEN-1" -and $t.name -ceq "github-status.token") "only the generic file: it is used, trimmed"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "OWNER-TOKEN-2")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "OWNER-TOKEN-2" -and $t.name -ceq "github-status.own.token") "a per-owner file (owner in lower case) beats the generic one"
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Other"
    Check ($t.token -ceq "GENERIC-TOKEN-1") "another owner falls back to the generic file"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "   `r`n")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "GENERIC-TOKEN-1") "an empty per-owner file is no token: the generic one is used"
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.token") -Force
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "") "an empty per-owner file and no generic one: no token"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.a b.token"), "ODD-OWNER-TOKEN")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "a b"
    Check ($t.token -ceq "") "an owner name with a character outside letters, digits, dot, dash and underscore reads no file, even one that exists"
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "..\evil"
    Check ($t.token -ceq "") "an owner name with path characters reads no file"
    $t = Read-HordeNightlyStatusToken -Dir (Join-Path $stDir "nope") -Owner "Own"
    Check ($t.token -ceq "") "a missing folder: no token, no error"

    # The post: the request, then what is said of it. A stand-in sender takes the place of GitHub.
    $script:StSeen = @()
    $okSender = { param($Uri, $Headers, $Body, $TimeoutSeconds) $script:StSeen += [pscustomobject]@{ uri = $Uri; headers = $Headers; body = $Body; timeout = $TimeoutSeconds } }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $okSender
    $q = $script:StSeen[0]
    Check ($script:StSeen.Count -eq 1 -and $q.uri -ceq "https://api.github.com/repos/Own/Rep/statuses/0123456789abcdef0123456789abcdef01234567") ("one POST to the statuses url of the sha (" + $q.uri + ")")
    $bj = $q.body | ConvertFrom-Json
    Check ($bj.state -ceq "success" -and $bj.context -ceq "postmerge-net" -and $bj.description -ceq "night x") "the body is the state, the context postmerge-net and the description"
    Check ($q.headers["Authorization"] -ceq ("Bearer " + $stPlant) -and $q.headers["Accept"] -ceq "application/vnd.github+json" -and $q.headers["User-Agent"] -ceq "horde-nightly-net") "the headers: bearer token, accept, user agent"
    Check ($q.timeout -eq 30) "a 30 second timeout"
    Check ($line -like "*posted*" -and $line -like "*Own/Rep*" -and $line -like "*01234567*" -and $line -notlike ("*" + $stPlant + "*")) ("the result line says it was posted and never carries the token (" + $line + ")")
    # A sender that throws, with the token and the header in its own message (a hostile worst case).
    $bad = { param($Uri, $Headers, $Body, $TimeoutSeconds) throw ("The remote server returned an error: (403) Forbidden. Authorization: Bearer " + $Headers["Authorization"].Substring(7) + " " + ("z" * 600)) }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $bad
    Check ($line -like "*NOT posted*" -and $line -like "*403*") ("a failed post says so with its HTTP status (" + $line + ")")
    Check ($line -notlike ("*" + $stPlant + "*") -and $line -notlike "*Bearer*" -and $line -notlike "*Authorization*") "and the line carries neither the token nor a header"
    Check ($line.Length -lt 300) ("and is short (" + $line.Length + ")")
    $bare = { param($Uri, $Headers, $Body, $TimeoutSeconds) throw ("connection to the host failed for " + $Headers["Authorization"].Substring(7) + " after 30 s") }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $bare
    Check ($line -like "*NOT posted*" -and $line -notlike ("*" + $stPlant + "*")) ("a message that holds the bare token is scrubbed of it (" + $line + ")")
    $line = Send-HordeNightlyCommitStatus -Repo "not a repo" -Sha "0123456789abcdef" -State "success" -Description "d" -Token $stPlant -Sender $okSender
    Check ($line -like "*NOT posted*" -and $script:StSeen.Count -eq 1) "a repo name that is not OWNER/REPO is refused before any request"
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "../x" -State "success" -Description "d" -Token $stPlant -Sender $okSender
    Check ($line -like "*NOT posted*" -and $script:StSeen.Count -eq 1) "a sha that is not hex is refused before any request"

    # The whole list: one post per repo row, on its tip, each with its owner's token.
    $script:StSeen = @()
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "OWNER-TOKEN-2")
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), "GENERIC-TOKEN-1")
    $rowA = StRow -Still @("a") -Accepted @("a")
    $rowB = StRow -Newly @("n"); $rowB.repo = "Elsewhere/Two"; $rowB.tip = "fedcba9876543210fedcba9876543210fedcba98"
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 2) ("two rows, two posts (" + $script:StSeen.Count + ")")
    Check ($script:StSeen[0].headers["Authorization"] -ceq "Bearer OWNER-TOKEN-2" -and $script:StSeen[0].uri -like "*/repos/Own/Rep/statuses/0123456789abcdef*") "the first repo uses its owner's token, on its tip"
    Check ($script:StSeen[1].headers["Authorization"] -ceq "Bearer GENERIC-TOKEN-1" -and $script:StSeen[1].uri -like "*/repos/Elsewhere/Two/statuses/fedcba98*") "the second owner has no file of its own: the generic token"
    Check (($script:StSeen[0].body | ConvertFrom-Json).state -ceq "success" -and ($script:StSeen[1].body | ConvertFrom-Json).state -ceq "failure") "each row gets the state its own night earned"
    Check ((($lines -join "`n") -notlike "*TOKEN-*")) "no returned line carries any token"
    # No token for one owner: nothing posted for that repo, and the line names the repo.
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.token") -Force
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 1 -and $script:StSeen[0].uri -like "*/repos/Own/Rep/*") "no token for the second owner: only the first repo is posted"
    Check (@($lines | Where-Object { $_ -like "*no status token: no commit status posted*" -and $_ -like "*Elsewhere/Two*" }).Count -eq 1) ("and one line says no token, naming that repo (" + ($lines -join " | ") + ")")
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.own.token") -Force
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 0 -and @($lines | Where-Object { $_ -like "*no status token: no commit status posted*" }).Count -eq 2) "no token file at all: nothing posted, a line for each repo"
    # A throwing sender never throws out of the list, and the rest still go.
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), $stPlant)
    $script:StSeen = @()
    $thrower = { param($Uri, $Headers, $Body, $TimeoutSeconds) if ($Uri -like "*/Own/*") { throw ("boom " + $Headers["Authorization"]) }; $script:StSeen += $Uri }
    $threw = $false; $lines = @()
    try { $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $thrower) } catch { $threw = $true }
    Check (-not $threw) "a sender that throws does not throw out of the list"
    Check ($script:StSeen.Count -eq 1 -and @($lines | Where-Object { $_ -like "*Own/Rep*NOT posted*" }).Count -eq 1) "the failed repo is said, the other repo is still posted"
    Check ((($lines -join "`n") -notlike ("*" + $stPlant + "*")) -and (($lines -join "`n") -notlike "*Bearer*")) "and no line carries the token or the header"
    # A row with no tip is not posted.
    $rowC = StRow; $rowC.tip = ""
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowC) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 0 -and @($lines | Where-Object { $_ -like "*NOT posted*" }).Count -eq 1) "a repo with no tip sha posts nothing and says so"
} finally { Remove-Item -LiteralPath $stDir -Recurse -Force -ErrorAction SilentlyContinue }
$rpt = New-HordeNightlyReport -Date "2026-12-02" -Repos @((StRow -Still @("a"))) -StatusLines @("STATUS postmerge-net Own/Rep 01234567: success posted")
Check ($rpt -like "*STATUS postmerge-net Own/Rep 01234567: success posted*") "the report carries the status lines it is given"


Write-Host ""
Write-Host "--- T-0562 review: plan first, post after the report; the real sender against a local listener; accepting a red by hand ---" -ForegroundColor Cyan
$stDir2 = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-status2-" + [guid]::NewGuid().ToString("N"))
$stSrv = $null; $stSrvPs = $null
try {
    [void][System.IO.Directory]::CreateDirectory($stDir2)
    [System.IO.File]::WriteAllText((Join-Path $stDir2 "github-status.token"), $stPlant)
    # 5. The plan decides and says "posting next"; nothing is sent until the plan is sent.
    $script:StSeen2 = @()
    $okSender2 = { param($Uri, $Headers, $Body, $TimeoutSeconds) $script:StSeen2 += $Uri }
    $rowP = StRow -Still @("a") -Accepted @("a"); $rowP.baselineSet = $true
    $plan = @(New-HordeNightlyStatusPlan -Rows @($rowP) -ReportName $stRep -TokenDir $stDir2 -CoverageFloorPercent 90)
    Check ($plan.Count -eq 1 -and $plan[0].state -ceq "success" -and $script:StSeen2.Count -eq 0) "planning decides the state and sends nothing"
    Check ($plan[0].line -like "*Own/Rep 01234567: success decided, posting next*" -and $plan[0].line -like "*baseline set*") ("the plan line says what was decided, posting next, and baseline set (" + $plan[0].line + ")")
    Check ($plan[0].line -notlike ("*" + $stPlant + "*")) "and never holds the token"
    $res = @(Send-HordeNightlyStatusPlan -Plan $plan -Sender $okSender2)
    Check ($script:StSeen2.Count -eq 1 -and $res.Count -eq 1 -and $res[0] -like "*Own/Rep 01234567: success posted*" -and $res[0] -like "*baseline set*") ("sending the plan posts and says posted (" + ($res -join " | ") + ")")
    $planNone = @(New-HordeNightlyStatusPlan -Rows @($rowP) -ReportName $stRep -TokenDir (Join-Path $stDir2 "nope"))
    Check ($planNone[0].line -like "*Own/Rep: no status token: no commit status posted*" -and $planNone[0].state -ceq "success") "a plan with no token says so in its line"
    $script:StSeen2 = @()
    $resNone = @(Send-HordeNightlyStatusPlan -Plan $planNone -Sender $okSender2)
    Check ($script:StSeen2.Count -eq 0 -and $resNone[0] -like "*no status token*") "and sending it posts nothing"
    $rptB = "THREW"; try { $rptB = New-HordeNightlyReport -Date "2026-12-02" -Repos @((StRow -Still @("a", "b") -Accepted @("a"))) } catch { $rptB = "THREW " + $_.Exception.Message }
    Check ($rptB -like "*accepted red: a*" -and $rptB -notlike "*accepted red: b*") "the report lists only the still-red units that are accepted"
    $rpt2 = New-HordeNightlyReport -Date "2026-12-02" -Repos @((StRow -Still @("a") -Accepted @("a"))) -StatusLines @("postmerge-net Own/Rep 01234567: success decided, posting next")
    Check ($rpt2 -like "*accepted red*a*T-0001*C*") ("the report lists each accepted red that is still red with its owning task (" + (@($rpt2 -split "`n" | Where-Object { $_ -like "*accepted red*" }) -join " | ") + ")")

    # The API base is a parameter: only GitHub, or this machine over http, may get the token.
    $script:StSeen2 = @()
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef" -State "success" -Description "d" -Token $stPlant -Sender $okSender2 -ApiBase "https://evil.example.com"
    Check ($line -like "*NOT posted*" -and $script:StSeen2.Count -eq 0 -and $line -notlike ("*" + $stPlant + "*")) "an API base that is not GitHub or localhost gets no request and no token"
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef" -State "success" -Description "d" -Token $stPlant -Sender $okSender2 -ApiBase "http://api.github.com"
    Check ($line -like "*NOT posted*" -and $script:StSeen2.Count -eq 0) "plain http to GitHub is refused"
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef" -State "success" -Description "d" -Token $stPlant -Sender $okSender2 -ApiBase "http://127.0.0.1:8080/"
    Check ($line -like "*posted*" -and $script:StSeen2.Count -eq 1 -and $script:StSeen2[0] -ceq "http://127.0.0.1:8080/repos/Own/Rep/statuses/0123456789abcdef") ("a local http base is allowed, and a trailing slash is not doubled (" + ($script:StSeen2 -join ",") + ")")

    # 7. THE REAL SENDER, against a listener of this machine's own, in this shell. Windows PowerShell 5.1's Invoke-RestMethod refuses User-Agent and
    # Accept inside -Headers, so a sender built on it would have failed on the first real night with nothing in the suite to say so.
    $probe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $probe.Start(); $stPort = $probe.LocalEndpoint.Port; $probe.Stop()
    $stLog = Join-Path $stDir2 "seen.jsonl"
    $stSrv = New-Object System.Net.HttpListener
    $stSrv.Prefixes.Add("http://127.0.0.1:" + $stPort + "/")
    $started = $true
    try { $stSrv.Start() } catch { $started = $false }
    Check $started ("the stand-in GitHub listens on 127.0.0.1:" + $stPort)
    if ($started) {
        $srvCode = {
            param($Listener, $LogPath, $Count)
            for ($i = 0; $i -lt $Count; $i++) {
                $ctx = $Listener.GetContext()
                $req = $ctx.Request
                $sr = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
                $body = $sr.ReadToEnd()
                $rec = [ordered]@{ method = $req.HttpMethod; path = $req.Url.AbsolutePath; body = $body; auth = ("" + $req.Headers["Authorization"]); accept = ("" + $req.Headers["Accept"]); ua = ("" + $req.UserAgent); ctype = ("" + $req.ContentType) } | ConvertTo-Json -Compress
                Add-Content -LiteralPath $LogPath -Value $rec
                $code = 201
                if ($body -like "*FAIL4*") { $code = 422 } elseif ($body -like "*FAIL5*") { $code = 500 } elseif ($body -like "*REDIR*") { $code = 302; $ctx.Response.RedirectLocation = "http://127.0.0.1:1/elsewhere" }
                $out = [System.Text.Encoding]::UTF8.GetBytes('{"message":"stand-in"}')
                $ctx.Response.StatusCode = $code
                $ctx.Response.ContentType = "application/json"
                $ctx.Response.ContentLength64 = $out.Length
                $ctx.Response.OutputStream.Write($out, 0, $out.Length)
                $ctx.Response.Close()
            }
        }
        $stSrvPs = [powershell]::Create()
        [void]$stSrvPs.AddScript($srvCode).AddArgument($stSrv).AddArgument($stLog).AddArgument(4)
        $stSrvAsync = $stSrvPs.BeginInvoke()
        $base = "http://127.0.0.1:" + $stPort
        $sha40 = "0123456789abcdef0123456789abcdef01234567"
        $l1 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "success" -Description "night ok" -Token $stPlant -ApiBase $base
        $l2 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "failure" -Description "FAIL4 night" -Token $stPlant -ApiBase $base
        $l3 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "error" -Description "FAIL5 night" -Token $stPlant -ApiBase $base
        $l5 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "success" -Description "REDIR night" -Token $stPlant -ApiBase $base
        [void]$stSrvAsync.AsyncWaitHandle.WaitOne(20000)
        $seen = @(); if (Test-Path -LiteralPath $stLog) { $seen = @(Get-Content -LiteralPath $stLog | ForEach-Object { $_ | ConvertFrom-Json }) }
        Check ($seen.Count -eq 4) ("the listener saw four requests (" + $seen.Count + ")")
        Check ($l5 -like "*NOT posted*" -and $l5 -like "*302*" -and $l5 -notlike ("*" + $stPlant + "*")) ("a redirect is not followed (the token would go with it): NOT posted with its 302 (" + $l5 + ")")
        if ($seen.Count -ge 1) {
            $q = $seen[0]
            Check ($q.method -ceq "POST") "the real sender uses POST"
            Check ($q.path -ceq ("/repos/Own/Rep/statuses/" + $sha40)) ("the path is /repos/OWNER/REPO/statuses/SHA (" + $q.path + ")")
            $qb = $q.body | ConvertFrom-Json
            Check ($qb.state -ceq "success" -and $qb.context -ceq "postmerge-net" -and $qb.description -ceq "night ok") "the JSON body is state, context postmerge-net and description"
            Check ($q.auth -ceq ("Bearer " + $stPlant)) "the Authorization header is Bearer plus the token"
            Check ($q.accept -ceq "application/vnd.github+json") ("the Accept header arrived (" + $q.accept + ")")
            Check ($q.ua -ceq "horde-nightly-net") ("the User-Agent arrived (" + $q.ua + ")")
            Check ($q.ctype -like "application/json*") ("and the body is sent as JSON (" + $q.ctype + ")")
        }
        Check ($l1 -like "*Own/Rep*success posted*") ("a 201 is posted (" + $l1 + ")")
        Check ($l2 -like "*NOT posted*" -and $l2 -like "*422*" -and $l2 -notlike ("*" + $stPlant + "*") -and $l2 -notlike "*Bearer*") ("a 4xx is a NOT posted line with its status and no token (" + $l2 + ")")
        Check ($l3 -like "*NOT posted*" -and $l3 -like "*500*" -and $l3 -notlike ("*" + $stPlant + "*") -and $l3 -notlike "*Bearer*") ("a 5xx is a NOT posted line with its status and no token (" + $l3 + ")")
        $stSrv.Close(); $stSrv = $null
        # 8. A host that accepts the connection and never answers: the post gives up at its timeout, it does not wait for the box's own limit.
        $hang = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $hang.Start(); $hangPort = $hang.LocalEndpoint.Port
        $hangAccept = $hang.AcceptTcpClientAsync()
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $l6 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "success" -Description "hang" -Token $stPlant -ApiBase ("http://127.0.0.1:" + $hangPort) -TimeoutSeconds 1
        $clock.Stop()
        try { if ($hangAccept.IsCompleted) { $hangAccept.Result.Close() } } catch { }
        $hang.Stop()
        Check ($l6 -like "*NOT posted*" -and $l6 -notlike ("*" + $stPlant + "*") -and $l6 -notlike "*Bearer*") ("a host that never answers is a NOT posted line with no token (" + $l6 + ")")
        Check ($clock.Elapsed.TotalSeconds -lt 10) ("and the post gave up near its 1 second timeout, not at the box's own limit (" + [int]$clock.Elapsed.TotalSeconds + " s)")
        $l4 = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha $sha40 -State "success" -Description "closed" -Token $stPlant -ApiBase $base
        Check ($l4 -like "*NOT posted*" -and $l4 -notlike ("*" + $stPlant + "*") -and $l4 -notlike "*Bearer*") ("a connection that is refused is a NOT posted line with no token (" + $l4 + ")")
    }
} finally {
    if ($null -ne $stSrv) { try { $stSrv.Close() } catch { } }
    if ($null -ne $stSrvPs) { try { $stSrvPs.Dispose() } catch { } }
    Remove-Item -LiteralPath $stDir2 -Recurse -Force -ErrorAction SilentlyContinue
}

# Accepting a red by hand: the only way, beside the first-night seed, into the accepted set.
$acc = Join-Path $root "tools\nightly\Accept-NightlyRed.ps1"
$exe = (Get-Process -Id $PID).Path
$aw = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-accept-" + [guid]::NewGuid().ToString("N"))
try {
    $repoDir = Join-Path $aw "Own__Rep"; [void][System.IO.Directory]::CreateDirectory($repoDir)
    $sp = Join-Path $repoDir "state.json"
    $seedRec = '{ "by": "seed", "at": "2026-12-01", "task": "", "reason": "first night baseline" }'
    function Write-AcceptState { param([string]$Units = '"a|ps51": "red", "g|ps51": "green"', [string]$Accepted = ('"s|ps51": ' + $seedRec)) [System.IO.File]::WriteAllText($sp, ('{ "lastTip": "abc", "units": { ' + $Units + ' }, "pending": [], "acceptedReds": { ' + $Accepted + ' } }')) }
    function Run-Accept { param([string[]]$More, [string]$Mutex = "")
        $mx = $(if ($Mutex -ne "") { $Mutex } else { "Local\horde-accept-test-" + [guid]::NewGuid().ToString("N") })
        $o = @(& $exe -NoProfile -ExecutionPolicy Bypass -File $acc -WorkRoot $aw -MutexName $mx @More)
        return [pscustomobject]@{ code = $LASTEXITCODE; out = ($o -join "`n") }
    }
    $good = @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "known flake owned by the lane")
    Write-AcceptState
    $r = Run-Accept -More $good
    $st = ConvertFrom-HordeJson ([System.IO.File]::ReadAllText($sp))
    Check ($r.code -eq 0) ("a good call exits 0 (" + $r.code + ": " + $r.out + ")")
    Check ($st.acceptedReds.'a|ps51'.by -ceq "U" -and $st.acceptedReds.'a|ps51'.task -ceq "T-0562" -and $st.acceptedReds.'a|ps51'.reason -ceq "known flake owned by the lane" -and $st.acceptedReds.'a|ps51'.at -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$') "the entry keeps who, when (UTC), the task and the reason"
    Check ($st.acceptedReds.'s|ps51'.by -ceq "seed" -and $st.lastTip -ceq "abc" -and $st.units.'a|ps51' -ceq "red") "the seeded entry, the tip and the verdicts are kept"
    Check (-not (Test-Path -LiteralPath ($sp + ".tmp"))) "no half-written file is left"
    $before = [System.IO.File]::ReadAllText($sp)
    $r = Run-Accept -More $good
    Check ($r.code -ne 0 -and $r.out -like "*already accepted*" -and [System.IO.File]::ReadAllText($sp) -ceq $before) "a unit already accepted is refused and the file is untouched"
    Write-AcceptState -Units ('"a|ps51": "red", "g|ps51": "green", "Node|MixedCase": "red", "pytest-node|' + ("x" * 400) + '": "red"')
    $r = Run-Accept -More @("-Repo", "Own/Rep", "-Unit", ("pytest-node|" + ("x" * 400)), "-Task", "T-0562", "-By", "U", "-Reason", "a long node id")
    Check ($r.code -eq 0) ("the real command accepts a unit id of over 300 characters (" + $r.code + ": " + $r.out + ")")
    $r = Run-Accept -More @("-Repo", "Own/Rep", "-Unit", "node|mixedcase", "-Task", "T-0562", "-By", "U", "-Reason", "wrong case")
    Check ($r.code -ne 0 -and $r.out -like "*differs only in case*") ("and refuses an id that differs only in case, naming the exact one (" + $r.out + ")")
    Write-AcceptState
    $refusals = @(
        @("a missing task", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-By", "U", "-Reason", "r")),
        @("a malformed task", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-12", "-By", "U", "-Reason", "r")),
        @("a task that is not a task id", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "fix it", "-By", "U", "-Reason", "r")),
        @("a missing by", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-0562", "-Reason", "r")),
        @("a malformed by", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U!?", "-Reason", "r")),
        @("an empty reason", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "  ")),
        @("a reason with a line break", @("-Repo", "Own/Rep", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "line one`nline two")),
        @("a malformed repo", @("-Repo", "Own", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "r")),
        @("a repo with no state", @("-Repo", "Own/Nothing", "-Unit", "a|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "r")),
        @("a unit that is green", @("-Repo", "Own/Rep", "-Unit", "g|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "r")),
        @("a unit that is not in the saved verdicts", @("-Repo", "Own/Rep", "-Unit", "zzz|ps51", "-Task", "T-0562", "-By", "U", "-Reason", "r"))
    )
    foreach ($rf in $refusals) {
        Write-AcceptState
        $before = [System.IO.File]::ReadAllText($sp)
        $r = Run-Accept -More $rf[1]
        Check ($r.code -ne 0 -and [System.IO.File]::ReadAllText($sp) -ceq $before) ("refused, nothing written: " + $rf[0] + " (exit " + $r.code + ")")
    }
    [System.IO.File]::WriteAllText($sp, '{ "lastTip": "abc", "units": { "a|ps51": "red" }, "pending": [] }')
    $before = [System.IO.File]::ReadAllText($sp)
    $r = Run-Accept -More $good
    Check ($r.code -ne 0 -and $r.out -like "*baseline*" -and [System.IO.File]::ReadAllText($sp) -ceq $before) "a state with no accepted set yet (before the first-night seed) refuses: the seed is not pre-empted by hand"
    Write-AcceptState
    $before = [System.IO.File]::ReadAllText($sp)
    $busy = "Local\horde-accept-test-" + [guid]::NewGuid().ToString("N")
    $lock = New-Object System.Threading.Mutex($true, $busy)
    try { $r = Run-Accept -More $good -Mutex $busy } finally { $lock.ReleaseMutex(); $lock.Dispose() }
    Check ($r.code -ne 0 -and $r.out -like "*holds the lock*" -and [System.IO.File]::ReadAllText($sp) -ceq $before) "while the net holds its lock nothing is written"
    [System.IO.File]::WriteAllText($sp, "{ not json")
    $r = Run-Accept -More $good
    Check ($r.code -ne 0 -and [System.IO.File]::ReadAllText($sp) -ceq "{ not json") "an unreadable state is refused and left as it is"
    # Nothing adds itself: no function of the net's own night puts a unit into the set.
    $state0 = @{ lastTip = "a"; units = @{ "x" = "red" }; pending = @(); acceptedReds = @{} }
    $nx = SimNight -State $state0 -Verdicts @{ "x" = "red"; "y" = "red" }
    $nx2 = SimNight -State $nx.state -Verdicts @{ "x" = "red"; "y" = "red" }
    $nx3 = SimNight -State $nx2.state -Verdicts @{ "x" = "red"; "y" = "red" }
    Check (@($nx3.state.acceptedReds.Keys).Count -eq 0 -and $nx3.status.state -ceq "failure") "three nights of the same reds with nobody accepting: the set stays empty and the status stays failure"
} finally { Remove-Item -LiteralPath $aw -Recurse -Force -ErrorAction SilentlyContinue }

Complete-HordeSuite -Success "the night's commit status is success only for a complete night with nothing newly red (a flaky red included), failure for any newly red unit, error when the night proves nothing; its description is short ASCII naming the counts and the report; the token comes from a per-owner file, else the generic one, and never reaches a line; a missing token or a throwing sender posts nothing and never fails the night"
