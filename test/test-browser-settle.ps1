# DOES Stop-HordeTestBrowser WAIT FOR EVERY PROCESS OF THE BROWSER TO BE GONE, AND STAY BOUNDED WHEN ONE NEVER IS?
#
# T-0584. The end-of-suite check "the browser the suite started is ended, every process of it, and its
# profile removed" failed now and then (ten nightly logs 2026-10-26 .. 12-08, test-pwa-browser and
# the hosted relay's accounts suite, both shells), once with its own text saying "ended, profile removed": the job
# said no process was alive and the profile was gone, yet the outside instrument
# (Get-HordeTestBrowserProcesses, a Win32_Process snapshot by command line) still listed a chrome
# process an instant after the stop. test/test-browser-cleanup.ps1 already waits up to 10 s for that
# instrument; the suites' own check did not. This test makes the race certain, without Chrome: a real
# throwaway process in a real job stands for the browser, and Get-HordeTestBrowserProcesses is replaced
# by a stand-in that lists a process id for a fixed time after the stop starts (a child that is slow to
# leave the snapshot), or for ever.
#   1. SLOW CHILD: the stand-in lists id 777001 for 2 s. After Stop-HordeTestBrowser returns, the
#      suite's check (zero processes, by the same instrument) must hold at once, and left must be 0.
#   2. NEVER GONE: the stand-in lists id 777002 for ever. Stop must return within its deadline (set to
#      3 s here), say left >= 1 and NAME the id, and still remove the profile.
# Needs only PowerShell and cmd.exe. Windows only (a job object).

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "test\lib\Browser.ps1")
Set-StrictMode -Version Latest

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-bsettle-" + [guid]::NewGuid().ToString("N").Substring(0, 12))
[void][System.IO.Directory]::CreateDirectory($work)
$cmdExe = Join-Path $env:SystemRoot "System32\cmd.exe"

function New-FakeBrowser {
    # A browser handle as Start-HordeTestBrowser makes one, but over a throwaway process (ping, 60 s) in
    # a kill-on-close job of this process, and an empty profile folder.
    $profileDir = Join-Path $work ("hb-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    [void][System.IO.Directory]::CreateDirectory($profileDir)
    $started = [HordeTestBrowserJobV1]::Start($cmdExe, ('"' + $cmdExe + '" /c ping -n 60 127.0.0.1 > nul'), $profileDir)
    return [pscustomobject]@{ pid = [int]$started[1]; port = 0; profile = $profileDir; job = [long]$started[0]; stopped = $false }
}

try {
    Write-Host ""
    Write-Host "--- a child that is slow to leave the process snapshot ---" -ForegroundColor Cyan
    $script:fakeIds = @(777001)
    $script:fakeUntil = 2.0
    $script:fakeClock = $null
    function Get-HordeTestBrowserProcesses {
        param([string]$ProfileDir)
        if ($null -eq $script:fakeClock) { return @() }
        if ($script:fakeUntil -gt 0 -and $script:fakeClock.Elapsed.TotalSeconds -ge $script:fakeUntil) { return @() }
        return @($script:fakeIds)
    }
    $b1 = New-FakeBrowser
    Check ([HordeTestBrowserJobV1]::Active($b1.job) -ge 1) "CONTROL: the stand-in browser is up in its job"
    $script:fakeClock = [System.Diagnostics.Stopwatch]::StartNew()
    Check (@(Get-HordeTestBrowserProcesses -ProfileDir $b1.profile).Count -eq 1) "CONTROL: the stand-in instrument lists the slow child while the clock is young"
    $e1 = Stop-HordeTestBrowser -Browser $b1
    # The suites' own check, verbatim in shape: nothing left by the stop's account, and nothing by the instrument.
    $outside = @(Get-HordeTestBrowserProcesses -ProfileDir $b1.profile).Count
    Check ($e1.left -eq 0 -and $e1.profileGone -and $outside -eq 0) ("after the stop returns, no process of the browser is listed (left " + $e1.left + ", outside " + $outside + ", said: " + $e1.said + ")")

    Write-Host ""
    Write-Host "--- a process that never goes: the stop is bounded and names it ---" -ForegroundColor Cyan
    $script:fakeIds = @(777002)
    $script:fakeUntil = 0
    $script:HordeTestBrowserSettleSeconds = 3
    $b2 = New-FakeBrowser
    $script:fakeClock = [System.Diagnostics.Stopwatch]::StartNew()
    $wall = [System.Diagnostics.Stopwatch]::StartNew()
    $e2 = Stop-HordeTestBrowser -Browser $b2
    $took = $wall.Elapsed.TotalSeconds
    Check ($took -lt 9) ("the stop returned within its deadline instead of hanging (" + [math]::Round($took, 1) + " s)")
    Check ($e2.left -ge 1) ("it reports the process as left (left " + $e2.left + ")")
    Check (("" + $e2.said) -match '777002') ("it names the id that was still there (said: " + $e2.said + ")")
    Check ($e2.profileGone) "its profile is still removed"
    $e2b = Stop-HordeTestBrowser -Browser $b2
    Check ($e2b.profileGone) "stopping it again is safe"
} finally {
    for ($i = 0; $i -lt 20 -and (Test-Path -LiteralPath $work); $i++) {
        if ((Split-Path -Leaf $work) -match '\Ahorde-bsettle-[0-9a-f]{12}\z') { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $work) { Start-Sleep -Milliseconds 250 }
    }
}
Check (-not (Test-Path -LiteralPath $work)) "the test's own folder is gone"

Complete-HordeSuite -Success "Stop-HordeTestBrowser waits until the outside instrument lists no process of the browser, within a deadline, and names any id still there"
