# Mutations of the nightly net's spawn timing (T-0611): once a night, median and p90 of shell start-ups with the Windows build, one line in the log and the report.
# Run: powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-spawn-timing.psd1
@{
    Target = "core\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "timing-never-written-to-the-report"
           Find = 'foreach ($a in @($SpawnLines)) {'
           Replace = 'foreach ($a in @()) {' }
        @{ Name = "build-number-missing"
           Find = 'return ($b + "." + $u)'
           Replace = 'return $b' }
        @{ Name = "a-timing-exception-fails-the-night"
           Find = 'return [pscustomobject]@{ ok = $false; line = (ConvertTo-HordeNightlyText ("SPAWN TIMING not measured: " + $_.Exception.Message)); rows = @() }'
           Replace = 'throw $_' }
        @{ Name = "a-missing-shell-is-spawned-anyway"
           Find = 'if (-not (Test-Path -LiteralPath $sh.exe -PathType Leaf)) {'
           Replace = 'if ($false) {' }
        @{ Name = "p90-is-the-maximum"
           Find = 'p90 = [int][math]::Round($v[$rank - 1], 0, $round)'
           Replace = 'p90 = [int][math]::Round($v[$v.Count - 1], 0, $round)' }
        @{ Name = "help-is-timed-as-often-as-bare"
           Find = '{ $BareCount } else { $HelpCount }'
           Replace = '{ $BareCount } else { $BareCount }' }
    )
}
