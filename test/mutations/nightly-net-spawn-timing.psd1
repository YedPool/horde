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
        @{ Name = "a-build-with-no-ubr-is-unknown"
           Find = 'if ($u -notmatch ''^\d+$'') { return $b }'
           Replace = 'if ($u -notmatch ''^\d+$'') { return "unknown" }' }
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
        @{ Name = "the-time-budget-is-never-checked"
           Find = 'if ($sw.Elapsed.TotalSeconds -ge $BudgetSeconds) {'
           Replace = 'if ($false) {' }
        @{ Name = "one-bad-spawn-discards-the-whole-timing"
           Find = '} catch { $why = "" + $_.Exception.Message }'
           Replace = '} catch { throw }' }
        @{ Name = "a-spawn-that-exits-non-zero-is-timed-anyway"
           Find = 'if ($p.ExitCode -ne 0) {'
           Replace = 'if ($false) {' }
        @{ Name = "a-spawn-past-its-timeout-is-waited-for-and-trusted"
           Find = 'if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {'
           Replace = 'if (-not $p.WaitForExit()) {' }
    )
}
