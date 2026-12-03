# Mutations of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, that the report says what was decided and then what happened,
# and that the state carries the accepted reds. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = 'status-subset-run-posts'
           Find = 'if (@($Only).Count -gt 0 -or $Limit -gt 0) { $statusLines ='
           Replace = 'if ($false) { $statusLines =' }
        @{ Name = 'status-report-not-told-of-the-decision'
           Find = '-CoverageFloorPercent $CoverageFloorPercent -StatusLines $statusLines'
           Replace = '-CoverageFloorPercent $CoverageFloorPercent' }
        @{ Name = 'status-report-not-rewritten-with-the-result'
           Find = '-StatusLines $postLines'
           Replace = '' }
        @{ Name = 'status-decision-not-logged'
           Find = 'foreach ($sl in $statusLines) { Write-NightlyNetLine $sl }'
           Replace = '' }
        @{ Name = 'status-sender-not-used'
           Find = '$statusSend = { param($Uri, $Headers, $Body, $TimeoutSeconds) & $senderPath -Uri $Uri -Headers $Headers -Body $Body -TimeoutSeconds $TimeoutSeconds }.GetNewClosure() }'
           Replace = '$statusSend = $null }' }
        @{ Name = 'status-token-dir-ignored'
           Find = '-TokenDir $StatusTokenDir -CoverageFloorPercent $CoverageFloorPercent)'
           Replace = '-TokenDir (Join-Path $WorkRoot "no-secrets") -CoverageFloorPercent $CoverageFloorPercent)' }
        @{ Name = 'status-guards-nothing-owed-lost'
           Find = '$st = $gAns.state'
           Replace = '$st = $(if ($gAns.state -ceq "nothing owed") { "green" } else { $gAns.state })' }
        @{ Name = 'status-guards-sha-lost'
           Find = 'text = $text; sha = $gAns.sha }'
           Replace = 'text = $text }' }
        @{ Name = 'status-acceptance-not-saved'
           Find = '-Date $Date -AcceptedReds $Row.acceptedReds'
           Replace = '-Date $Date' }
    )
}
