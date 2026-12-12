# Does a clock advance while a wait runs? (T-0599)
# Used by test-node-act.ps1 and test-clock-advance.ps1.

function Test-HordeClockAdvanced {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Clock,
        [scriptblock]$Pause = { param($ms) Start-Sleep -Milliseconds $ms },
        [scriptblock]$Reference = $null
    )
    $c1 = & $Clock
    & $Pause 30
    return (((& $Clock) - $c1) -ge 25)
}
