# Mutations of core/NightlyNet.ps1's stale fleet meter alarm (T-0588 slice 2). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-meter-stale-core.psd1
@{
    Target = "core\NightlyNet.ps1"
    Suite  = "test\test-nightly-meter.ps1"
    Mutations = @(
        @{ Name = "meter-threshold-ignored"
           Find = 'if ($ageMs -le [long]($StaleHours * 3600000)) { return @() }'
           Replace = '' }
        @{ Name = "meter-threshold-off-by-one-side"
           Find = 'if ($ageMs -le [long]($StaleHours * 3600000)) { return @() }'
           Replace = 'if ($ageMs -lt [long]($StaleHours * 3600000)) { return @() }' }
        @{ Name = "meter-never-set-up-alarms"
           Find = 'if (-not [bool]$st.exists) { return @() }'
           Replace = '' }
        @{ Name = "meter-no-rows-alarms"
           Find = 'if ($null -eq $st.PSObject.Properties["newest"] -or [long]$st.newest -le 0) { return @() }'
           Replace = '' }
        @{ Name = "meter-unreadable-is-silent"
           Find = 'if (-not $Read.ok) {'
           Replace = 'if ($false) {' }
        @{ Name = "meter-alarm-without-the-fix"
           Find = 'its scheduled tasks may be missing: run fleet-metrics/register-schedule.ps1'
           Replace = 'its scheduled tasks may be missing' }
        @{ Name = "meter-lines-left-out-of-the-report"
           Find = 'foreach ($a in @($MeterLines)) { if ("" + $a -ne "") { $lines += ("" + $a) } }'
           Replace = '' }
        @{ Name = "meter-answer-not-picked-from-the-json-line"
           Find = 'if ($run.code -eq 0 -and $obj.Count -gt 0) { $text = ("" + $obj[$obj.Count - 1]).Trim() }'
           Replace = '' }
        @{ Name = "meter-heartbeat-ignored-rows-age-used"
           Find = 'if ($null -ne $st.PSObject.Properties["lastCollectAt"] -and $null -ne $st.lastCollectAt) { $beat = [long]$st.lastCollectAt }'
           Replace = '' }
        @{ Name = "meter-no-heartbeat-no-fallback-to-rows"
           Find = 'if ($stamp -le 0) { $what = "its newest row"; $stamp = $newest }'
           Replace = '' }
        @{ Name = "meter-heartbeat-preferred-over-nothing-only-when-rows"
           Find = 'if ($stamp -le 0) { return @() }'
           Replace = 'if ($stamp -le 0 -or $newest -le 0) { return @() }' }
        @{ Name = "meter-status-creates-nothing-check-dropped"
           Find = '$env:HORDE_HOME = $HordeHome'
           Replace = '$env:HORDE_HOME = $before' }
    )
}
