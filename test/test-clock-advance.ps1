# DOES THE "CLOCK ADVANCES WHILE A WAIT RUNS" CHECK SURVIVE A COARSE TIMER, AND STILL CATCH A CLOCK THAT DOES NOT?
#
# T-0599. test-node-act.ps1 slept 30 ms and required the node's clock to move 25 ms. The node's clock is
# the high-resolution Stopwatch; Start-Sleep on Windows PowerShell 5.1 is bound to the 15.6 ms system
# timer tick, and Start-Sleep 30 can return after one tick (about 16 ms). The check compared two clocks of
# different resolution and went red in the nightly runs of 12-05 and 12-10 on PS 5.1. This suite runs the
# shared check (test\lib\ClockAdvance.ps1) in a fixture world whose sleep is that worst-case coarse timer,
# and proves the check still fails when the clock under test is frozen, in the wrong unit, or the wait does
# not wait.
#
# NEUTRAL NAMES ONLY (CONTRIBUTING 14).

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "test\lib\ClockAdvance.ps1")

$tick = 15.625
# The fixture world: $script:real is the independent reference (what really elapsed), $script:t is what the
# clock under test shows. A coarse sleep of n ms lasts at least one tick and only whole ticks below n:
# Sleep(30) lasts 15.625 ms in the worst phase. Start-Sleep on Windows PowerShell 5.1 CAN return after one
# 15.6 ms timer tick; that was not observed on this box (300 real sleeps here gave a minimum of 30.3 ms).
# The nightly failed on this check on 12-05 and in the 12-10 night run.
$script:real = 0.0
$script:t = 0.0
function Reset-World { $script:real = 0.0; $script:t = 0.0 }
# No GetNewClosure here: a closure gets its own $script: scope and would not move the world.
$coarse = { param($ms) $d = [Math]::Max($tick, [Math]::Floor($ms / $tick) * $tick); $script:real += $d; $script:t += $d }
$ref = { $script:real }
$tClock = { $script:t }

Write-Host ""
Write-Host "--- a coarse timer ---" -ForegroundColor Cyan
Reset-World
Check ((Test-HordeClockAdvanced -Clock $tClock -Pause $coarse -Reference $ref)) "a clock that keeps true time passes when the sleep is the worst-case coarse tick (Sleep 30 lasting 15.625 ms)"
Reset-World
$coarse30 = { param($ms) $script:real += $tick; $script:t += $tick }
Check ((Test-HordeClockAdvanced -Clock $tClock -Pause $coarse30 -Reference $ref)) "a clock that keeps true time passes when EVERY sleep, whatever its length, lasts one tick"

Write-Host ""
Write-Host "--- the check can still fail ---" -ForegroundColor Cyan
Reset-World
$noClock = { 0.0 }
Check (-not (Test-HordeClockAdvanced -Clock $noClock -Pause $coarse -Reference $ref)) "a clock that never advances fails the check"
Reset-World
$secClock = { $script:t / 1000.0 }
Check (-not (Test-HordeClockAdvanced -Clock $secClock -Pause $coarse -Reference $ref)) "a clock in seconds, not milliseconds, fails the check"
Reset-World
$microClock = { $script:t * 1000.0 }
Check (-not (Test-HordeClockAdvanced -Clock $microClock -Pause $coarse -Reference $ref)) "a clock in microseconds, not milliseconds, fails the check"
Reset-World
$noWait = { param($ms) }
Check (-not (Test-HordeClockAdvanced -Clock $tClock -Pause $noWait -Reference $ref)) "a wait that does not wait fails the check (it ends, it does not hang)"
Reset-World
$slowClock = { $script:t / 2.0 }
Check (-not (Test-HordeClockAdvanced -Clock $slowClock -Pause $coarse -Reference $ref)) "a clock that runs at half speed fails the check"

Write-Host ""
Write-Host "--- the real timer ---" -ForegroundColor Cyan
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$realClock = { [double][System.Diagnostics.Stopwatch]::GetTimestamp() * 1000.0 / [double][System.Diagnostics.Stopwatch]::Frequency }
$bad = 0
foreach ($i in 1..20) { if (-not (Test-HordeClockAdvanced -Clock $realClock)) { $bad++ } }
Check ($bad -eq 0) ("the Stopwatch clock passes the check against the real sleep, 20 runs (" + $bad + " failed, " + $sw.ElapsedMilliseconds + " ms)")
$frozen = 0
foreach ($i in 1..3) { if (Test-HordeClockAdvanced -Clock { 5.0 }) { $frozen++ } }
Check ($frozen -eq 0) "a frozen clock fails against the real sleep too"

Complete-HordeSuite -Success "the clock-advance check holds on a coarse timer and still fails on a clock that does not move"
