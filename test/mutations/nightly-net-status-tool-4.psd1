# Mutations (part 4 of 5, split so each run fits the local gate) of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, that the report
# says what was decided and then what happened, that the state is saved before anything is posted, the seed marker and the checked record. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool-4.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = 'status-posts-when-the-state-could-not-be-saved'
           Find = 'if (-not $earlySaved) { $statusPlan = @() }'
           Replace = 'if (-not $earlySaved) { }' }
        @{ Name = 'seed-marker-not-written'
           Find = 'if ($true -eq $Row.baselineSet) { Write-HordeNightlySeedMarker -StatePath $Ctx.statePath -Date $Date }'
           Replace = '' }
        @{ Name = 'seed-marker-not-read'
           Find = '-Date $Date -SeededAt $seededAt'
           Replace = '-Date $Date' }
    )
}
