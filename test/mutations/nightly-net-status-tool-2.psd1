# Mutations (part 2 of 5, split so each run fits the local gate) of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, that the report
# says what was decided and then what happened, that the state is saved before anything is posted, the seed marker and the checked record. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool-2.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = 'status-decision-not-logged'
           Find = 'foreach ($sl in $statusLines) { Write-NightlyNetLine $sl }'
           Replace = '' }
        @{ Name = 'status-sender-not-used'
           Find = '$statusSend = { param($Uri, $Headers, $Body, $TimeoutSeconds) & $senderPath -Uri $Uri -Headers $Headers -Body $Body -TimeoutSeconds $TimeoutSeconds }.GetNewClosure() }'
           Replace = '$statusSend = $null }' }
        @{ Name = 'status-token-dir-ignored'
           Find = '-TokenDir $StatusTokenDir -CoverageFloorPercent $CoverageFloorPercent)'
           Replace = '-TokenDir (Join-Path $WorkRoot "no-secrets") -CoverageFloorPercent $CoverageFloorPercent)' }
    )
}
