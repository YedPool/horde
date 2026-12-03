# Mutations of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, and that the report says what it did.
# Run: powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "status-subset-run-posts"
           Find = 'if (@($Only).Count -gt 0 -or $Limit -gt 0) { $statusLines ='
           Replace = 'if ($false) { $statusLines =' }
        @{ Name = "status-report-not-told-of-it"
           Find = '-CoverageFloorPercent $CoverageFloorPercent -StatusLines $statusLines'
           Replace = '-CoverageFloorPercent $CoverageFloorPercent' }
        @{ Name = "status-lines-not-logged"
           Find = 'foreach ($sl in $statusLines) { Write-NightlyNetLine $sl }'
           Replace = '' }
        @{ Name = "status-sender-not-used"
           Find = '$statusSend = { param($Uri, $Headers, $Body, $TimeoutSeconds) & $senderPath -Uri $Uri -Headers $Headers -Body $Body -TimeoutSeconds $TimeoutSeconds }.GetNewClosure() }'
           Replace = '$statusSend = $null }' }
        @{ Name = "status-token-dir-ignored"
           Find = '-TokenDir $StatusTokenDir -Sender $statusSend)'
           Replace = '-TokenDir (Join-Path $WorkRoot "no-secrets") -Sender $statusSend)' }
    )
}
