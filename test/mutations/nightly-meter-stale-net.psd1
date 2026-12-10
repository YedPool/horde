# Mutations of tools/NightlyNet.ps1's hand-over of the stale fleet meter alarm to the report (T-0588 slice 2). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-meter-stale-net.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "meter-lines-not-in-first-report"
           Find = '-StatusLines $statusLines -MeterLines $meterLines'
           Replace = '-StatusLines $statusLines' }
        @{ Name = "meter-lines-not-in-rewritten-report"
           Find = '-StatusLines $postLines -MeterLines $meterLines'
           Replace = '-StatusLines $postLines' }
        @{ Name = "meter-suite-run-reads-the-real-meter"
           Find = 'if ($meterCliPath -eq "" -and $AtTime -eq "" -and $HeavySlotScript -eq "") {'
           Replace = 'if ($meterCliPath -eq "") {' }
        @{ Name = "meter-alarm-not-logged"
           Find = 'foreach ($ml in $meterLines) { Write-NightlyNetLine $ml }'
           Replace = '' }
    )
}
