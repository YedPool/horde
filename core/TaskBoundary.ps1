# core/TaskBoundary - the one place a scheduled task's repeating trigger is built (T-0588, after T-0397).
#
# WHY A SHARED FILE. Three registration sites each built `New-ScheduledTaskTrigger -Once -At (Get-Date)...` by hand:
# fleet-metrics/register-schedule.ps1, fleet-db/register-sync.ps1 and core/schedule/WindowsTaskScheduler.ps1. A Get-Date
# value carries the local UTC offset, and the scheduler stores it in StartBoundary as e.g. 2026-12-09T20:02:49-05:00.
# An offset pins ONE UTC instant, so after the clocks change the repetition's anchor sits an hour off local time
# (T-0397: the nightly task registered with -05:00 fired an hour off after 11-01). The nightly's fix was a wall-clock
# string; this file holds that one rule for every site. No Set-StrictMode here: this file is dot-sourced.

function Get-HordeTaskWallClockBoundary {
    # A moment as a StartBoundary: WALL-CLOCK time, no offset and no Z (T-0397, T-0588). yyyy-MM-ddTHH:mm:ss.
    param([datetime]$Time)
    return ($Time.ToString("yyyy-MM-dd'T'HH:mm:ss", [System.Globalization.CultureInfo]::InvariantCulture))
}

function New-HordeRepeatingTaskTrigger {
    # A once-trigger that starts -StartAfterMinutes from now and repeats every -EveryMinutes, for
    # -DurationDays (0: for ever). Built and NOT registered: New-ScheduledTaskTrigger never touches the scheduler.
    param([int]$StartAfterMinutes = 1, [Parameter(Mandatory = $true)][int]$EveryMinutes, [int]$DurationDays = 0)
    $parts = @{ Once = $true; At = (Get-Date).AddMinutes($StartAfterMinutes); RepetitionInterval = (New-TimeSpan -Minutes $EveryMinutes) }
    if ($DurationDays -gt 0) { $parts["RepetitionDuration"] = (New-TimeSpan -Days $DurationDays) }
    $trigger = New-ScheduledTaskTrigger @parts
    # The cmdlet writes the offset (or Z) of the local time it was given; replace it with the wall-clock text (T-0588).
    $trigger.StartBoundary = Get-HordeTaskWallClockBoundary -Time $parts["At"]
    return $trigger
}
