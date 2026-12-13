# Mutations of how the hosted relay's tooling tears a dev down (relays/cloudflare/Wrangler.ps1,
# Stop-HordeCloudflareRelayDev and Remove-HordeCloudflareRelayWork; T-0619): the runtime ends a moment
# after its host and may hold files in the dev's folder meanwhile. Run:
#   powershell -File tools\Mutate.ps1 -Spec relays\cloudflare\test\mutations\cloudflare-wrangler-teardown.psd1
# relays\cloudflare\test\test-cloudflare-teardown.ps1 must fail for every one. Every find string occurs once.
@{
    Target = "relays\cloudflare\Wrangler.ps1"
    Suite  = "relays\cloudflare\test\test-cloudflare-teardown.ps1"
    Environment = @{ HORDE_FAIL_FAST = "1" }
    Mutations = @(
        @{ Name = "removal-tried-once"
           Find = 'if ($clock.ElapsedMilliseconds -ge $WaitMs) { break }'
           Replace = 'if ($true) { break }' }
        @{ Name = "removal-failure-reason-dropped"
           Find = '" ms: " + $last))'
           Replace = '" ms"))' }
        @{ Name = "children-not-waited-for"
           Find = 'if ($left -gt 0 -and -not $k.HasExited) { $null = $k.WaitForExit($left) }'
           Replace = 'if ($false) { }' }
        @{ Name = "children-not-found-before-the-host-ends"
           Find = '$kids = @(Get-HordeCloudflareRelayChildren -RootId $p.Id)'
           Replace = '$kids = @()' }
    )
}
