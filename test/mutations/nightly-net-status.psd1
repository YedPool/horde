# Mutations of the commit status the night posts (T-0562): what it decides (core\NightlyNet.ps1, the target), the token it
# reads, the request it makes and what it never says. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status.psd1
@{
    Target = "core\NightlyNet.ps1"
    Suite  = "test\test-nightly-status.ps1"
    Mutations = @(
        @{ Name = "status-newly-red-is-not-failure"
           Find = 'if ($newly -gt 0 -or $guardsRed) { $state = "failure" }'
           Replace = 'if ($guardsRed) { $state = "failure" }' }
        @{ Name = "status-guards-red-is-not-failure"
           Find = 'if ($newly -gt 0 -or $guardsRed) { $state = "failure" }'
           Replace = 'if ($newly -gt 0) { $state = "failure" }' }
        @{ Name = "status-unrun-is-success"
           Find = 'elseif ($incomplete -ne "" -or $unrun -gt 0 -or $hung -gt 0 -or $guardsBad) { $state = "error" }'
           Replace = 'elseif ($incomplete -ne "" -or $hung -gt 0 -or $guardsBad) { $state = "error" }' }
        @{ Name = "status-incomplete-is-success"
           Find = 'elseif ($incomplete -ne "" -or $unrun -gt 0 -or $hung -gt 0 -or $guardsBad) { $state = "error" }'
           Replace = 'elseif ($unrun -gt 0 -or $hung -gt 0 -or $guardsBad) { $state = "error" }' }
        @{ Name = "status-hung-is-success"
           Find = 'elseif ($incomplete -ne "" -or $unrun -gt 0 -or $hung -gt 0 -or $guardsBad) { $state = "error" }'
           Replace = 'elseif ($incomplete -ne "" -or $unrun -gt 0 -or $guardsBad) { $state = "error" }' }
        @{ Name = "status-new-red-not-counted"
           Find = '$newly = (& $count "newlyRed") + (& $count "newRed")'
           Replace = '$newly = (& $count "newlyRed")' }
        @{ Name = "status-flaky-culprit-clears-the-red"
           Find = 'if ($culprits -gt $newly) { $newly = $culprits }'
           Replace = '' }
        @{ Name = "status-description-not-cut"
           Find = 'if ($desc.Length -gt 140) { $desc = $desc.Substring(0, 140) }'
           Replace = '' }
        @{ Name = "status-description-not-ascii"
           Find = '$desc = $desc -replace "[^\x20-\x7E]", "?"'
           Replace = '' }
        @{ Name = "token-per-owner-file-ignored"
           Find = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"), "github-status.token")) {'
           Replace = 'foreach ($name in @("github-status.token")) {' }
        @{ Name = "token-generic-fallback-dropped"
           Find = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"), "github-status.token")) {'
           Replace = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"))) {' }
        @{ Name = "token-owner-path-characters-allowed"
           Find = 'if ("" + $Owner -notmatch ''^[A-Za-z0-9_.-]+$'') { return $none }'
           Replace = '' }
        @{ Name = "token-empty-file-counts"
           Find = 'if ($t -ne "") { return [pscustomobject]@{ token = $t; name = $name } }'
           Replace = 'return [pscustomobject]@{ token = $t; name = $name }' }
        @{ Name = "post-error-keeps-the-token"
           Find = 'if ($Token -ne "") { $m = $m.Replace($Token, "***") }'
           Replace = '' }
        @{ Name = "post-error-keeps-the-bearer-header"
           Find = '$m = $m -replace ''(?i)\b(Bearer|Basic)\s+\S+'', ''***'''
           Replace = '' }
        @{ Name = "post-error-keeps-the-authorization-name"
           Find = '$m = $m -replace ''(?i)authorization\S*'', ''header'''
           Replace = '' }
        @{ Name = "post-error-not-cut"
           Find = 'if ($t.Length -gt 120) { $t = $t.Substring(0, 120) }'
           Replace = '' }
        @{ Name = "post-context-wrong"
           Find = 'context = "postmerge-net"'
           Replace = 'context = "nightly"' }
        @{ Name = "post-timeout-too-long"
           Find = '[string]$Token, [scriptblock]$Sender = $null, [int]$TimeoutSeconds = 30)'
           Replace = '[string]$Token, [scriptblock]$Sender = $null, [int]$TimeoutSeconds = 300)' }
        @{ Name = "post-user-agent-dropped"
           Find = '"User-Agent" = "horde-nightly-net"'
           Replace = '"X-Agent" = "horde-nightly-net"' }
        @{ Name = "post-repo-not-checked"
           Find = 'if ("" + $Repo -notmatch ''^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'')'
           Replace = 'if ($false)' }
        @{ Name = "post-sha-not-checked"
           Find = 'if ("" + $Sha -notmatch ''^[0-9a-fA-F]{7,64}$'')'
           Replace = 'if ($false)' }
        @{ Name = "post-no-token-still-posts"
           Find = 'if ($tok.token -eq "") { $lines +='
           Replace = 'if ($false) { $lines +=' }
        @{ Name = "post-no-token-line-without-repo"
           Find = '$lines += ("postmerge-net " + $repo + ": no status token: no commit status posted"); continue }'
           Replace = '$lines += ("postmerge-net: no status token: no commit status posted"); continue }' }
    )
}
