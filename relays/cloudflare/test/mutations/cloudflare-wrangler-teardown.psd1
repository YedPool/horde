# Mutations of how the hosted relay's tooling tears a dev down (relays/cloudflare/Wrangler.ps1,
# Stop-HordeCloudflareRelayDev and Remove-HordeCloudflareRelayWork; T-0619): the runtime ends a moment
# after its host and may hold files in the dev's folder meanwhile. Run:
#   powershell -File tools\Mutate.ps1 -Spec relays\cloudflare\test\mutations\cloudflare-wrangler-teardown.psd1
# relays\cloudflare\test\test-cloudflare-teardown.ps1 must fail for every one. Every find string occurs once.
@{
    Target = "relays\cloudflare\Wrangler.ps1"
    Suite  = "relays\cloudflare\test\test-cloudflare-teardown.ps1"
    Environment = @{ HORDE_FAIL_FAST = "1" }
    PassCodes = @(0, 3)
    Mutations = @(
        @{ Name = "removal-tried-once"
           Find = 'if ($clock.ElapsedMilliseconds -ge $WaitMs) { break }'
           Replace = 'if ($true) { break }' }
        @{ Name = "removal-failure-reason-dropped"
           Find = '" ms: " + $last + $(if'
           Replace = '" ms" + $(if' }
        @{ Name = "removal-failure-left-files-dropped"
           Find = 'Select-Object -First 3 | ForEach-Object { $_.FullName })'
           Replace = 'Select-Object -First 0 | ForEach-Object { $_.FullName })' }
        @{ Name = "removal-guard-off"
           Find = 'if (-not (Test-HordeCloudflareRelayWorkPath -Path $Path)) { return'
           Replace = 'if ($false) { return' }
        @{ Name = "removal-guard-ignores-the-folder-it-is-under"
           Find = 'foreach ($t in @([System.IO.Path]::GetTempPath(), $env:TEMP)) {'
           Replace = 'foreach ($t in @([System.IO.Path]::GetTempPath(), $env:TEMP)) { return $true' }
        @{ Name = "removal-guard-ignores-the-name"
           Find = "-cnotmatch '^horde-cf-[a-z-]+-') { return `$false }"
           Replace = "-cnotmatch '.') { return `$false }" }
        @{ Name = "children-not-waited-for"
           Find = 'if ($left -gt 0 -and -not $k.HasExited) { $null = $k.WaitForExit($left) }'
           Replace = 'if ($false) { }' }
        @{ Name = "children-older-than-the-host-counted"
           Find = '-lt $born) { continue }'
           Replace = '-lt $born -and $false) { continue }'
           Expect = "survives"
           Reason = "A process older than the host is one whose id the host's parent reused; no suite can make the system hand out an id that way, and a stale one would only be waited for (it is not ended), so the suite sees nothing either way." }
        @{ Name = "children-not-found-before-the-host-ends"
           Find = '$kids = @(Get-HordeCloudflareRelayChildren -RootId $p.Id)'
           Replace = '$kids = @()' }
    )
}
