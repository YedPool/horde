# Does a clock advance while a wait runs? (T-0599)
# Used by test-node-act.ps1 and test-clock-advance.ps1.
#
# The node's clock is the high-resolution Stopwatch; Start-Sleep on Windows PowerShell 5.1 is bound to the
# 15.6 ms system timer tick, so "sleep 30 ms, then require 25 ms" compared two clocks of different
# resolution and went red in the nightly runs of 12-05 and 12-10. This waits by an independent monotonic
# reference (the Stopwatch, or a fixture's), sleeping in small steps until the reference shows -FloorMs, and
# then requires the clock under test to have moved as far as the reference did. The clock is read before
# the reference starts and after it stops, so a clock on the same counter cannot come out short; a frozen
# clock, a clock in another unit or one that runs slow still fails, and so does a wait that never waits.

function Test-HordeClockAdvanced {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Clock,
        [scriptblock]$Pause = { param($ms) Start-Sleep -Milliseconds $ms },
        [scriptblock]$Reference = $null,
        [double]$FloorMs = 50
    )
    $sw = $null
    if ($null -eq $Reference) {
        $sw = [System.Diagnostics.Stopwatch]::new()
        $Reference = { $sw.Elapsed.TotalMilliseconds }.GetNewClosure()
    }
    $c1 = & $Clock
    if ($null -ne $sw) { $sw.Start() }
    $r0 = & $Reference
    # Bounded: a pause that does not wait ends the loop by count, not by hanging.
    for ($i = 0; $i -lt 400 -and ((& $Reference) - $r0) -lt $FloorMs; $i++) { & $Pause 5 }
    $waited = (& $Reference) - $r0
    $c2 = & $Clock
    if ($waited -lt $FloorMs) { return $false }
    $moved = $c2 - $c1
    # Not shorter than what really elapsed (1 ms for rounding), and in milliseconds: a microsecond
    # clock would show 1000 times more, far past this ceiling.
    # The +1000 is a scheduling allowance for a loaded machine, not a measured bound.
    return ($moved -ge ($waited - 1) -and $moved -le (20 * $waited + 1000))
}
