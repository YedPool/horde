# DO THE NIGHTLY TASKS REGISTER AT NORMAL PRIORITY (4), NOT THE WINDOWS DEFAULT (7)? T-0605.
#
# A task registered with the Windows default priority 7 (below normal) hands that lower CPU and IO priority to every child
# it starts. Measured per unit, the scheduled nightly ran about 1.37x slower than the same work started at normal priority,
# and the night missed its window. tools/nightly/Register-NightlyTask.ps1 and Register-NightlyRetryTask.ps1 must register
# with -Priority 4.
#
# The dry run (-Plan) states the priority. The real registration is driven too: each script is run for real into a throwaway
# task folder (-TaskPath \HordeTest-<random>\, never \Horde\), the stored priority is read back from the scheduler, and the
# task and its folder are removed again.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
Set-StrictMode -Version Latest

$exe = (Get-Process -Id $PID).Path
$folder = "\HordeTest-" + [guid]::NewGuid().ToString("N").Substring(0, 10) + "\"
$specs = @(
    @{ label = "HordeNightlyNet"; script = "tools\nightly\Register-NightlyTask.ps1"; name = "HordeNightlyNet" }
    @{ label = "HordeNightlyRetry"; script = "tools\nightly\Register-NightlyRetryTask.ps1"; name = "HordeNightlyRetry" }
)

function Remove-HordeTestFolder {
    param([string]$Path)
    try {
        $svc = New-Object -ComObject "Schedule.Service"
        $svc.Connect()
        $svc.GetFolder("\").DeleteFolder($Path.Trim("\"), 0)
    } catch { }
}

# A run that was killed hard (a mutation-runner timeout, a power loss) never reaches the finally below, and its throwaway
# folder keeps a real nightly task with a 22:00 trigger. So every run first removes every \HordeTest-*\ folder and its tasks.
function Clear-HordeTestLeftovers {
    $svc = New-Object -ComObject "Schedule.Service"
    $svc.Connect()
    $top = $svc.GetFolder("\")
    foreach ($f in @($top.GetFolders(0))) {
        if ($f.Name -notlike "HordeTest-*") { continue }
        foreach ($t in @($f.GetTasks(1))) { $f.DeleteTask($t.Name, 0) }
        $top.DeleteFolder($f.Name, 0)
    }
    $svc2 = New-Object -ComObject "Schedule.Service"
    $svc2.Connect()
    return @(@($svc2.GetFolder("\").GetFolders(0)) | Where-Object { $_.Name -like "HordeTest-*" }).Count
}

try {
    Write-Host ""
    Write-Host "--- leftovers of a killed run are swept first ---" -ForegroundColor Cyan
    $leftCount = Clear-HordeTestLeftovers
    Check ($leftCount -eq 0) ("no \HordeTest-*\ folder is left from an earlier run (" + $leftCount + " left)")

    Write-Host ""
    Write-Host "--- the dry run states the priority ---" -ForegroundColor Cyan
    foreach ($s in $specs) {
        $o = @(& $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root $s.script) -Plan -HordeRoot $root -TaskPath $folder)
        $txt = $o -join "`n"
        Check ($LASTEXITCODE -eq 0 -and $txt -like "*dry run: nothing registered*") ($s.label + ": -Plan registers nothing (" + $LASTEXITCODE + ")")
        Check ($txt -like ("*task " + $folder + $s.name + "*")) ($s.label + ": -TaskPath moves the task to the throwaway folder")
        Check ($txt -like "*priority: 4 (normal*") ($s.label + ": -Plan says priority 4")
        $left = @(Get-ScheduledTask -TaskPath $folder -TaskName $s.name -ErrorAction SilentlyContinue)
        Check ($left.Count -eq 0) ($s.label + ": and the dry run left no task behind")
    }

    Write-Host ""
    Write-Host "--- the real registration, read back from the scheduler ---" -ForegroundColor Cyan
    foreach ($s in $specs) {
        # 2>&1 on a native call under Stop turns any stderr line into a terminating error in Windows PowerShell 5.1,
        # which would lose the diagnostic below; Continue keeps the child's output as text.
        $eap = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        try { $o = @(& $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root $s.script) -HordeRoot $root -TaskPath $folder 2>&1) } finally { $ErrorActionPreference = $eap }
        $txt = ($o | ForEach-Object { "" + $_ }) -join "`n"
        $task = $null
        try { $task = Get-ScheduledTask -TaskPath $folder -TaskName $s.name -ErrorAction Stop } catch { $task = $null }
        if ($null -eq $task) {
            Check $false ($s.label + ": registered into " + $folder + " and found again (exit " + $LASTEXITCODE + "): " + $txt)
            continue
        }
        $prio = Get-HordeTestMember -Object $task -Path "Settings.Priority"
        Check ($prio -eq 4) ($s.label + ": the stored priority is 4 (read back: " + $prio + ")")
        Check ($task.Settings.ExecutionTimeLimit -eq "PT10H30M" -and $task.Settings.MultipleInstances -eq "IgnoreNew") ($s.label + ": and the other settings are as before (10 h 30 min, IgnoreNew)")
        Unregister-ScheduledTask -TaskPath $folder -TaskName $s.name -Confirm:$false
        $gone = @(Get-ScheduledTask -TaskPath $folder -TaskName $s.name -ErrorAction SilentlyContinue)
        Check ($gone.Count -eq 0) ($s.label + ": the throwaway task is unregistered and gone")
    }
} finally {
    foreach ($s in $specs) {
        Get-ScheduledTask -TaskPath $folder -TaskName $s.name -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue
    }
    Remove-HordeTestFolder -Path $folder
}

Complete-HordeSuite -Success "both nightly registrars state and store task priority 4 (normal), read back from a throwaway scheduler folder that is removed again"
