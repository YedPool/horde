# Mutations (part 1 of 5, split so each run fits the local gate) of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, that the report
# says what was decided and then what happened, that the state is saved before anything is posted, the seed marker and the checked record. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool-1.psd1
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
    )
}
