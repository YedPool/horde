# Mutations of tools/NightlyNet.ps1 for T-0538: pytest-all logs its own verdict line (green, or finished with K red nodes).
# Run: powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-pytest-all-line.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "pytest-all-line-dropped"
           Find = 'Write-NightlyNetLine ($Ctx.repo + " pytest-all -> " + $(if ($nodes.Count -eq 0)'
           Replace = '[void]($Ctx.repo + " pytest-all -> " + $(if ($nodes.Count -eq 0)' }
        @{ Name = "red-nodes-called-green"
           Find = '$(if ($nodes.Count -eq 0) { "green" } else { "finished" })'
           Replace = '"green"' }
        @{ Name = "red-count-dropped"
           Find = '$(if ($nodes.Count -gt 0) { ", " + $nodes.Count + " nodes red" } else { "" })'
           Replace = '""' }
    )
}
