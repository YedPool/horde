# DOES THE NIGHT SAY SO WHEN THE FLEET METER'S DATA GOES STALE? (T-0588 slice 2)
#
# On 2026-10-21 the meter's two scheduled tasks were lost in the home move and its newest row stayed at that
# date for seven weeks, with nothing saying so. The nightly net runs from its own task, so it is the alarm that
# does not depend on the meter's schedule. core/NightlyNet.ps1 (Get-HordeNightlyMeterLines, Read-HordeNightlyMeterStatus)
# decides; fleet-metrics/cli.mjs `status --json` answers the age. Fixture data and a fake clock: nothing real is
# read or written, the meter database is a temp one this suite makes.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
Set-StrictMode -Version Latest
. (Join-Path $root "core\NightlyNet.ps1")

$now = [long]1796000000000   # a fixed instant: the fake clock
$hour = [long]3600000
function St { param([string]$Json) return [pscustomobject]@{ ok = $true; text = $Json; detail = "" } }

Write-Host ""
Write-Host "--- the decision: stale, fresh, never set up ---" -ForegroundColor Cyan
$stale = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 49 * $hour) + '}')) -NowMs $now)
Check ($stale.Count -eq 1) ("data 49 h old: one alarm line (" + $stale.Count + ")")
if ($stale.Count -eq 1) {
    Check ($stale[0] -clike "*meter*") "the line names which meter"
    Check ($stale[0] -clike "*2 days*") ("the line says how old (" + $stale[0] + ")")
    Check ($stale[0] -clike "*register-schedule.ps1*") "the line names the fix: fleet-metrics/register-schedule.ps1"
    Check ($stale[0] -clike "*scheduled tasks may be missing*") "the line says the likely cause"
}
$fresh = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 20 * 60000) + '}')) -NowMs $now)
Check ($fresh.Count -eq 0) "data 20 min old: no alarm"
$edge = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 2 * $hour) + '}')) -NowMs $now)
Check ($edge.Count -eq 0) "exactly 2 h old: not yet an alarm (the threshold is past 2 h)"
$over = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 2 * $hour - 60000) + '}')) -NowMs $now)
Check ($over.Count -eq 1) "2 h and a minute old: an alarm"
$ghost = @(Get-HordeNightlyMeterLines -Read (St '{"exists":false,"rows":9,"newest":1000}') -NowMs $now)
Check ($ghost.Count -eq 0) "no database (exists false): nothing is said, whatever else the answer holds"
# T-0588 liveness: the nightly reads at 06:00 to 06:30, the fleet's quietest hours, so rows alone would false-alarm on an idle fleet.
$idle = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 5 * $hour) + ',"lastCollectAt":' + ($now - 5 * 60000) + '}')) -NowMs $now)
Check ($idle.Count -eq 0) "an idle fleet (newest row 5 h old) with a collect run 5 min ago: no alarm"
$dead = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 60000) + ',"lastCollectAt":' + ($now - 49 * $hour) + '}')) -NowMs $now)
Check ($dead.Count -eq 1 -and $dead[0] -clike "*2 days*" -and $dead[0] -clike "*collect*" -and $dead[0] -clike "*register-schedule.ps1*") ("a fresh row but a collect run 49 h ago: the alarm, naming the last collect run (" + ($dead -join " | ") + ")")
$beatEdge = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":0,"newest":0,"lastCollectAt":' + ($now - 3 * $hour) + '}')) -NowMs $now)
Check ($beatEdge.Count -eq 1) "a database with no rows but a 3 h old heartbeat: the alarm"
$beatNone = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":0,"newest":0,"lastCollectAt":' + ($now - 5 * 60000) + '}')) -NowMs $now)
Check ($beatNone.Count -eq 0) "no rows but a fresh heartbeat: nothing is said"
$noBeat = @(Get-HordeNightlyMeterLines -Read (St ('{"exists":true,"rows":120,"newest":' + ($now - 49 * $hour) + ',"lastCollectAt":null}')) -NowMs $now)
Check ($noBeat.Count -eq 1) "an old database with no heartbeat falls back to the newest collect row: the alarm"
$never = @(Get-HordeNightlyMeterLines -Read (St '{"exists":false}') -NowMs $now)
Check ($never.Count -eq 0) "no meter database on this box: nothing is said (the meter was never set up here)"
$empty = @(Get-HordeNightlyMeterLines -Read (St '{"exists":true,"rows":0,"newest":0}') -NowMs $now)
Check ($empty.Count -eq 0) "a database that never had a row: nothing is said"
$bad = @(Get-HordeNightlyMeterLines -Read ([pscustomobject]@{ ok = $false; text = ""; detail = "node is not on the PATH" }) -NowMs $now)
Check ($bad.Count -eq 1 -and $bad[0] -clike "*could not be read*" -and $bad[0] -clike "*node is not on the PATH*") "a status that could not be read is said with its reason, never silent"
$junk = @(Get-HordeNightlyMeterLines -Read (St 'not json') -NowMs $now)
Check ($junk.Count -eq 1 -and $junk[0] -clike "*could not be read*") "an answer that is not JSON is said too"

Write-Host ""
Write-Host "--- the report carries the line in its head ---" -ForegroundColor Cyan
$row = [pscustomobject]@{ repo = "o/r"; tip = "a1b2c3d"; lastTip = "a1b2c3d"; merges = @(); guards = [pscustomobject]@{ state = "green"; text = "" }
    suiteCount = 3; unrunCount = 0; compare = [pscustomobject]@{ newlyRed = @(); stillRed = @(); newRed = @(); fixed = @(); skipped = @(); hung = @() }
    culprits = @(); notes = @(); incomplete = ""; pending = @() }
$rep = New-HordeNightlyReport -Date "2026-12-10" -Repos @($row) -MeterLines $stale
Check ($rep -clike "*register-schedule.ps1*") "the report text holds the meter alarm"
$headEnd = $rep.IndexOf("REPO ")
Check ($headEnd -gt 0 -and $rep.IndexOf("register-schedule.ps1") -lt $headEnd) "the alarm is in the head, before the first repo (the mail cut never touches the head)"
$quiet = New-HordeNightlyReport -Date "2026-12-10" -Repos @($row)
Check ($quiet -cnotlike "*meter*") "no meter lines given: the report is as before"

Write-Host ""
Write-Host "--- the real command: node cli.mjs status --json against a temp home ---" -ForegroundColor Cyan
$node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $node) {
    Write-Host "  [SKIP] no node here: the meter's own answer cannot be read" -ForegroundColor Yellow
} else {
    $cli = Join-Path $root "fleet-metrics\cli.mjs"
    $store = (Join-Path $root "fleet-metrics\store.mjs") -replace "\\", "/"
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-nightly-meter-" + [guid]::NewGuid().ToString("N"))
    $homeNone = Join-Path $tmp "none"; $homeOld = Join-Path $tmp "old"; $homeNew = Join-Path $tmp "new"
    foreach ($d in @($homeNone, $homeOld, $homeNew)) { [void][System.IO.Directory]::CreateDirectory($d) }
    $seed = Join-Path $tmp "seed.mjs"
    $js = @(
        "import { openStore } from 'file:///" + $store + "';",
        "const s = openStore(process.argv[2]);",
        "const at = Date.now() - Number(process.argv[3]);",
        "s.db.prepare(""INSERT INTO tokens_requests (source, at, request_id, session_id, orc, rank, model, family, input, output, cache_read, cache_write_5m, cache_write_1h, context_tokens, cost_usd) VALUES ('tokens', ?, 'r1', 's1', 'T', 'unknown', 'm', 'opus', 1, 1, 0, 0, 0, 1, 0.5)"").run(at);",
        "s.close();"
    )
    [System.IO.File]::WriteAllText($seed, ($js -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
    & $node.Source $seed $homeOld ([string](49 * 3600000))
    & $node.Source $seed $homeNew ([string](5 * 60000))

    $r = Read-HordeNightlyMeterStatus -CliPath $cli -HordeHome $homeNone
    Check ($r.ok) ("no meter database: the read works (" + $r.detail + ")")
    Check (-not (Test-Path -LiteralPath (Join-Path $homeNone "metrics"))) "and made nothing in the home (a check never creates the database)"
    Check (@(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())).Count -eq 0) "never set up: no alarm"
    $r = Read-HordeNightlyMeterStatus -CliPath $cli -HordeHome $homeOld
    $l = @(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()))
    Check ($l.Count -eq 1 -and $l[0] -clike "*2 days*") ("a 49 h old row in a real meter database: the alarm (" + ($l -join " | ") + ")")
    $r = Read-HordeNightlyMeterStatus -CliPath $cli -HordeHome $homeNew
    Check (@(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())).Count -eq 0) "a 5 min old row: no alarm"
    # T-0588 review: node may print a warning on stderr next to the JSON on stdout (Invoke-HordeNightlyProcess joins both).
    $warnCli = Join-Path $tmp "warn-cli.mjs"
    [System.IO.File]::WriteAllText($warnCli, ("console.error('(node:1) ExperimentalWarning: SQLite is an experimental feature');" + "`n" + "console.log(JSON.stringify({ exists: true, rows: 3, newest: Date.now() - 49 * 3600000 }));" + "`n"))
    $r = Read-HordeNightlyMeterStatus -CliPath $warnCli -HordeHome $homeNew
    Check ($r.ok) "a warning on stderr beside a valid answer: the read is ok"
    $l = @(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()))
    Check ($l.Count -eq 1 -and $l[0] -clike "*2 days*" -and $l[0] -cnotlike "*not understood*") ("the answer is still understood: the stale alarm, not 'not understood' (" + ($l -join " | ") + ")")
    $warnFresh = Join-Path $tmp "warn-fresh.mjs"
    [System.IO.File]::WriteAllText($warnFresh, ("console.error('warning: something');" + "`n" + "console.log(JSON.stringify({ exists: true, rows: 3, newest: Date.now() - 60000 }));" + "`n"))
    $r = Read-HordeNightlyMeterStatus -CliPath $warnFresh -HordeHome $homeNew
    Check (@(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())).Count -eq 0) "a warning beside a fresh answer: no alarm"
    $junkCli = Join-Path $tmp "junk-cli.mjs"
    [System.IO.File]::WriteAllText($junkCli, ("console.error('warning only');" + "`n" + "console.log('no json here');" + "`n"))
    $r = Read-HordeNightlyMeterStatus -CliPath $junkCli -HordeHome $homeNew
    $l = @(Get-HordeNightlyMeterLines -Read $r -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()))
    Check ($l.Count -eq 1 -and $l[0] -clike "*could not be read*") "no line parses: the visible alarm still rises"
    $r = Read-HordeNightlyMeterStatus -CliPath (Join-Path $tmp "no-such-cli.mjs") -HordeHome $homeNew
    Check (-not $r.ok) "a meter program that is not there: not ok, said by the report line"
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Complete-HordeSuite -Success "a stale fleet meter is named in the night's report, a fresh or never-set-up one is not"
