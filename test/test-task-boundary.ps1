# DO THE REPEATING SCHEDULED-TASK TRIGGERS CARRY A WALL-CLOCK StartBoundary, NO UTC OFFSET? (T-0588, after T-0397)
#
# core/TaskBoundary.ps1 and its three registration sites: fleet-metrics/register-schedule.ps1 (the two meter tasks),
# fleet-db/register-sync.ps1 (the db sync task) and core/schedule/WindowsTaskScheduler.ps1 (every Horde job).
# A StartBoundary with an offset (2026-12-09T20:02:49-05:00) pins one UTC instant, so after a clock change the task
# fires an hour off (the nightly hit it, T-0397). Triggers are built and read here, never registered:
# New-ScheduledTaskTrigger does not touch the scheduler.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "core\TaskBoundary.ps1")
. (Join-Path $root "core\Schedule.ps1")
. (Join-Path $root "core\schedule\WindowsTaskScheduler.ps1")

$wall = '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$'

Write-Host ""
Write-Host "--- the formatter ---" -ForegroundColor Cyan
Check ((Get-HordeTaskWallClockBoundary -Time ([datetime]"2026-12-09 20:02:49")) -ceq "2026-12-09T20:02:49") "a moment is written as wall-clock text with no offset and no Z"
Check ((Get-HordeTaskWallClockBoundary -Time ([datetime]"2026-03-08 03:30:00")) -ceq "2026-03-08T03:30:00") "CONTROL: a time on a clock-change day is written as it reads"

Write-Host ""
Write-Host "--- the meter tasks (fleet-metrics/register-schedule.ps1: every 15 and every 2 minutes, 3650 days) ---" -ForegroundColor Cyan
foreach ($m in @(15, 2)) {
    $t = New-HordeRepeatingTaskTrigger -StartAfterMinutes 1 -EveryMinutes $m -DurationDays 3650
    Check (("" + $t.StartBoundary) -match $wall) ("every " + $m + " min: StartBoundary '" + $t.StartBoundary + "' is wall-clock, no offset, no Z")
    Check (("" + $t.Repetition.Interval) -ceq ("PT" + $m + "M") -and ("" + $t.Repetition.Duration) -ceq "P3650D") ("every " + $m + " min: the repetition is kept (" + $t.Repetition.Interval + ", " + $t.Repetition.Duration + ")")
}

Write-Host ""
Write-Host "--- the db sync task (fleet-db/register-sync.ps1: every minute, 3650 days) ---" -ForegroundColor Cyan
$t = New-HordeRepeatingTaskTrigger -StartAfterMinutes 1 -EveryMinutes 1 -DurationDays 3650
Check (("" + $t.StartBoundary) -match $wall) ("StartBoundary '" + $t.StartBoundary + "' is wall-clock, no offset, no Z")

Write-Host ""
Write-Host "--- every Horde job (core/schedule/WindowsTaskScheduler.ps1, through its own task builder) ---" -ForegroundColor Cyan
$job = New-HordeScheduledJob -Name "Horde boundary TEST" -Folder "HordeTest" -Script "s" -HordeHome "h" -EveryMinutes 30 -TimeLimitMinutes 20 -Disabled
$task = New-HordeTaskSchedulerTask -Job $job -UserId "someone"
$tr = @($task.Triggers)
Check ($tr.Count -ge 1 -and ("" + $tr[0].StartBoundary) -match $wall) ("the job's repetition StartBoundary '" + $tr[0].StartBoundary + "' is wall-clock, no offset, no Z")
Check ($tr.Count -ge 1 -and ("" + $tr[0].Repetition.Interval) -ceq "PT30M") "and keeps its 30-minute repetition"
$ahead = ([datetime]::ParseExact(("" + $tr[0].StartBoundary), "yyyy-MM-dd'T'HH:mm:ss", [System.Globalization.CultureInfo]::InvariantCulture) - (Get-Date)).TotalMinutes
Check ($ahead -gt 28 -and $ahead -lt 31) ("and still starts one interval from now, in local wall-clock time (" + [math]::Round($ahead, 1) + " min ahead)")

Write-Host ""
Write-Host "--- the sites really use the shared builder (a hand-built trigger would bring the offset back) ---" -ForegroundColor Cyan
foreach ($f in @("fleet-metrics\register-schedule.ps1", "fleet-db\register-sync.ps1", "core\schedule\WindowsTaskScheduler.ps1")) {
    $src = [System.IO.File]::ReadAllText((Join-Path $root $f))
    Check ($src -match 'New-HordeRepeatingTaskTrigger' -and $src -notmatch 'New-ScheduledTaskTrigger\s+-Once') ($f + " builds its repeating trigger with New-HordeRepeatingTaskTrigger, not by hand")
}

Complete-HordeSuite -Success "every repeating task trigger Horde builds has a wall-clock StartBoundary with no UTC offset, so a clock change cannot move it"
