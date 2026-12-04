# Mutations of the commit status the night posts (T-0562): what it decides (core\NightlyNet.ps1, the target), the accepted reds, the token it
# reads, the request it makes and what it never says. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status.psd1
@{
    Target = "core\NightlyNet.ps1"
    Suite  = "test\test-nightly-status.ps1"
    Mutations = @(
        @{ Name = 'status-newly-red-is-not-failure'
           Find = 'if ($newly -gt 0 -or $unaccepted -gt 0 -or $guardsRed) { $state = "failure" }'
           Replace = 'if ($unaccepted -gt 0 -or $guardsRed) { $state = "failure" }' }
        @{ Name = 'status-unaccepted-still-red-is-not-failure'
           Find = 'if ($newly -gt 0 -or $unaccepted -gt 0 -or $guardsRed) { $state = "failure" }'
           Replace = 'if ($newly -gt 0 -or $guardsRed) { $state = "failure" }' }
        @{ Name = 'status-guards-red-is-not-failure'
           Find = 'if ($newly -gt 0 -or $unaccepted -gt 0 -or $guardsRed) { $state = "failure" }'
           Replace = 'if ($newly -gt 0 -or $unaccepted -gt 0) { $state = "failure" }' }
        @{ Name = 'status-nothing-ran-is-success'
           Find = 'elseif ($run -le 0 -or $incomplete -ne "" -or'
           Replace = 'elseif ($incomplete -ne "" -or' }
        @{ Name = 'status-incomplete-is-success'
           Find = '-or $incomplete -ne "" -or $unrun -gt 0'
           Replace = '-or $unrun -gt 0' }
        @{ Name = 'status-unrun-is-success'
           Find = '-or $unrun -gt 0 -or $hung -gt 0 -or $guardsBad'
           Replace = '-or $hung -gt 0 -or $guardsBad' }
        @{ Name = 'status-hung-is-success'
           Find = '-or $hung -gt 0 -or $guardsBad -or $oddNothing'
           Replace = '-or $guardsBad -or $oddNothing' }
        @{ Name = 'status-guards-not-run-is-success'
           Find = '-or $guardsBad -or $oddNothing'
           Replace = '-or $oddNothing' }
        @{ Name = 'status-unaccepted-count-zero'
           Find = '$unaccepted = @($still | Where-Object { $known -cnotcontains ("" + $_) }).Count'
           Replace = '$unaccepted = 0' }
        @{ Name = 'status-new-red-not-counted'
           Find = '$newly = (& $count $c "newlyRed") + (& $count $c "newRed")'
           Replace = '$newly = (& $count $c "newlyRed")' }
        @{ Name = 'status-flaky-culprit-clears-the-red'
           Find = 'if ($culprits -gt $newly) { $newly = $culprits }'
           Replace = '' }
        @{ Name = 'status-self-skips-not-counted'
           Find = 'if ($selfSkipped -gt 0) { $parts += ("" + $selfSkipped + " self-skipped") }'
           Replace = '' }
        @{ Name = 'row-acceptedreds-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete")) {' }
        @{ Name = 'row-incomplete-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "acceptedReds")) {' }
        @{ Name = 'row-unruncount-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("compare", "guards", "suiteCount", "incomplete", "acceptedReds")) {' }
        @{ Name = 'row-suitecount-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("compare", "guards", "unrunCount", "incomplete", "acceptedReds")) {' }
        @{ Name = 'row-guards-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("compare", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {' }
        @{ Name = 'row-compare-not-required'
           Find = 'foreach ($n in @("compare", "guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {'
           Replace = 'foreach ($n in @("guards", "unrunCount", "suiteCount", "incomplete", "acceptedReds")) {' }
        @{ Name = 'row-hung-not-required'
           Find = 'foreach ($n in @("newlyRed", "stillRed", "hung")) {'
           Replace = 'foreach ($n in @("newlyRed", "stillRed")) {' }
        @{ Name = 'row-stillred-not-required'
           Find = 'foreach ($n in @("newlyRed", "stillRed", "hung")) {'
           Replace = 'foreach ($n in @("newlyRed", "hung")) {' }
        @{ Name = 'row-newlyred-not-required'
           Find = 'foreach ($n in @("newlyRed", "stillRed", "hung")) {'
           Replace = 'foreach ($n in @("stillRed", "hung")) {' }
        @{ Name = 'row-empty-guards-state-ok'
           Find = '-or ("" + $Row.guards.state).Trim() -eq "")'
           Replace = ')'
           Expect = 'survives'
           Reason = 'an empty guards state is also not green, not RED and not a no-guard text, so the guardsBad term already makes it an error; this check only names it malformed' }
        @{ Name = 'row-count-not-a-number-ok'
           Find = 'foreach ($n in @("unrunCount", "suiteCount")) { if (-not [int]::TryParse(("" + $Row.$n), [ref]$i)) { return $n } }'
           Replace = '' }
        @{ Name = 'row-malformed-with-a-red-is-error'
           Find = '$st0 = $(if ((& $count $c0 "newlyRed") + (& $count $c0 "newRed") -gt 0) { "failure" } else { "error" })'
           Replace = '$st0 = "error"' }
        @{ Name = 'description-not-cut-to-room'
           Find = 'if ($head.Length -gt $room) { $head = $head.Substring(0, [Math]::Max(0, $room)) }'
           Replace = '' }
        @{ Name = 'description-report-name-cut-first'
           Find = '$tail = "; report " + $name'
           Replace = '$tail = "; report " + $name.Substring(0, [Math]::Min(4, $name.Length))' }
        @{ Name = 'description-tail-not-cut'
           Find = 'if ($tail.Length -gt 140) { $tail = $tail.Substring(0, 140) }'
           Replace = '' }
        @{ Name = 'description-not-ascii'
           Find = '$name = ("" + $ReportName) -replace "[^\x20-\x7E]", "?"'
           Replace = '$name = ("" + $ReportName)' }
        @{ Name = 'accepted-seed-takes-newly-red'
           Find = 'foreach ($u in @($Compare.stillRed)) { if ("" + $u -ne "") { $acc["" + $u] ='
           Replace = 'foreach ($u in (@($Compare.stillRed) + @($Compare.newlyRed))) { if ("" + $u -ne "") { $acc["" + $u] =' }
        @{ Name = 'accepted-seed-not-marked-seed'
           Find = 'by = "seed"; at = $Date; task = ""; reason = "first night baseline"'
           Replace = 'by = "auto"; at = $Date; task = ""; reason = "first night baseline"' }
        @{ Name = 'accepted-seed-wrong-reason'
           Find = 'reason = "first night baseline" }'
           Replace = 'reason = "baseline" }' }
        @{ Name = 'accepted-present-set-grows-by-itself'
           Find = 'if ($Stored -is [System.Collections.IDictionary]) { foreach ($k in @($Stored.Keys)) { $acc["" + $k] = $Stored[$k] } }'
           Replace = 'if ($Stored -is [System.Collections.IDictionary]) { foreach ($k in @($Stored.Keys)) { $acc["" + $k] = $Stored[$k] }; foreach ($u in @($Compare.stillRed)) { if (-not $acc.ContainsKey("" + $u)) { $acc["" + $u] = [pscustomobject]@{ by = "auto"; at = $Date; task = ""; reason = "" } } } }' }
        @{ Name = 'accepted-present-set-reads-as-seeded'
           Find = '    return [pscustomobject]@{ accepted = $acc; baselineSet = $false; dropped = $false }'
           Replace = '    return [pscustomobject]@{ accepted = $acc; baselineSet = $true; dropped = $false }' }
        @{ Name = 'state-accepted-kept-when-green'
           Find = 'if ($units.ContainsKey($k) -and ("" + $units[$k]) -ceq "red") { $accNext[$k] = $src[$k] }'
           Replace = '$accNext[$k] = $src[$k]' }
        @{ Name = 'state-accepted-dropped-when-not-run'
           Find = 'if ($units.ContainsKey($k) -and ("" + $units[$k]) -ceq "red") { $accNext[$k] = $src[$k] }'
           Replace = 'if ($Verdicts.ContainsKey($k) -and ("" + $units[$k]) -ceq "red") { $accNext[$k] = $src[$k] }' }
        @{ Name = 'state-accepted-fallback-lost'
           Find = 'if ($null -eq $src -and $State.ContainsKey("acceptedReds")) { $src = $State.acceptedReds }'
           Replace = '' }
        @{ Name = 'accept-task-not-checked'
           Find = 'if ("" + $Task -notmatch ''^T-\d{4,5}$'') {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-by-not-checked'
           Find = 'if ("" + $By -notmatch ''^[A-Za-z][A-Za-z0-9_-]{0,15}$'') {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-reason-not-checked'
           Find = 'if ($why -eq "" -or $why.Length -gt 200 -or $why -notmatch ''^[\x20-\x7E]+$'') {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-time-not-checked'
           Find = 'if ("" + $At -notmatch ''^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$'') {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-no-baseline-not-checked'
           Find = 'if ($null -eq $State.acceptedReds) {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-keeps-no-record'
           Find = '$acc[$key] = [pscustomobject]@{ by = $By; at = $At; task = $Task; reason = $why }'
           Replace = '$acc[$key] = [pscustomobject]@{ by = ""; at = ""; task = ""; reason = "" }' }
        @{ Name = 'compare-self-skip-not-listed'
           Find = 'if ($v -ceq "skip") { $selfSkip += $u; if ($was -ceq "red") { $skipRed += $u } elseif ($was -ceq "green") { $skipGreen += $u }; continue }'
           Replace = 'if ($v -ceq "skip") { if ($was -ceq "red") { $skipRed += $u } elseif ($was -ceq "green") { $skipGreen += $u }; continue }' }
        @{ Name = 'compare-self-skip-red-not-listed'
           Find = 'if ($v -ceq "skip") { $selfSkip += $u; if ($was -ceq "red") { $skipRed += $u } elseif ($was -ceq "green") { $skipGreen += $u }; continue }'
           Replace = 'if ($v -ceq "skip") { $selfSkip += $u; if ($was -ceq "green") { $skipGreen += $u }; continue }' }
        @{ Name = 'guards-nothing-owed-not-read'
           Find = 'if ($o.PSObject.Properties["repos"] -and @($o.repos).Count -eq 0) { $nothing = $true }'
           Replace = '' }
        @{ Name = 'guards-output-nothing-owed-not-read'
           Find = 'if ($stateLines.Count -gt 0 -and ("" + $stateLines[$stateLines.Count - 1]).Trim() -ceq "guards-wrap: nothing owed") { $state = "nothing owed" }'
           Replace = '' }
        @{ Name = 'guards-output-any-line-says-nothing-owed'
           Find = '$stateLines = @($lines | Where-Object { $_ -like "guards-wrap: *" -and'
           Replace = '$stateLines = @($lines | Where-Object { $_ -like "*" -and' }
        @{ Name = 'guards-output-red-is-green'
           Find = 'elseif ($c -eq 1) { $state = "RED" }'
           Replace = 'elseif ($c -eq 1) { $state = "green" }' }
        @{ Name = 'coverage-nothing-owed-reads-as-no-guards'
           Find = 'if ($gs -cne "green" -and $gs -cne "RED" -and $gs -cne "nothing owed" -and'
           Replace = 'if ($gs -cne "green" -and $gs -cne "RED" -and' }
        @{ Name = 'headline-nothing-owed-with-merges-clean'
           Find = 'if ($lt -eq "" -or $null -eq $un -or [int]$un -ne 0) { $gbad += $r.repo }'
           Replace = '' }
        @{ Name = 'report-accepted-red-lists-everything'
           Find = 'if (-not $r.acceptedReds.ContainsKey("" + $u)) { continue }'
           Replace = '' }
        @{ Name = 'report-accepted-red-no-task'
           Find = '"owned by " + $ar.task'
           Replace = '"owned by someone"' }
        @{ Name = 'token-per-owner-file-ignored'
           Find = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"), "github-status.token")) {'
           Replace = 'foreach ($name in @("github-status.token")) {' }
        @{ Name = 'token-generic-fallback-dropped'
           Find = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"), "github-status.token")) {'
           Replace = 'foreach ($name in @(("github-status." + $Owner.ToLowerInvariant() + ".token"))) {' }
        @{ Name = 'token-owner-path-characters-allowed'
           Find = 'if ("" + $Owner -notmatch ''^[A-Za-z0-9_.-]+$'') { return $none }'
           Replace = '' }
        @{ Name = 'token-empty-file-counts'
           Find = 'if ($t -ne "") { return [pscustomobject]@{ token = $t; name = $name } }'
           Replace = 'return [pscustomobject]@{ token = $t; name = $name }' }
        @{ Name = 'post-error-keeps-the-token'
           Find = 'if ($Token -ne "") { $m = $m.Replace($Token, "***") }'
           Replace = '' }
        @{ Name = 'post-error-keeps-the-bearer-header'
           Find = '$m = $m -replace ''(?i)\b(Bearer|Basic)\s+\S+'', ''***'''
           Replace = '' }
        @{ Name = 'post-error-keeps-the-authorization-name'
           Find = '$m = $m -replace ''(?i)authorization\S*'', ''header'''
           Replace = '' }
        @{ Name = 'post-error-not-cut'
           Find = 'if ($t.Length -gt 120) { $t = $t.Substring(0, 120) }'
           Replace = '' }
        @{ Name = 'post-context-wrong'
           Find = 'context = "postmerge-net"'
           Replace = 'context = "nightly"' }
        @{ Name = 'post-timeout-too-long'
           Find = '[scriptblock]$Sender = $null, [int]$TimeoutSeconds = 30, [string]$ApiBase'
           Replace = '[scriptblock]$Sender = $null, [int]$TimeoutSeconds = 300, [string]$ApiBase' }
        @{ Name = 'post-user-agent-dropped-from-headers'
           Find = '"User-Agent" = "horde-nightly-net"'
           Replace = '"X-Agent" = "horde-nightly-net"' }
        @{ Name = 'post-repo-not-checked'
           Find = 'if ("" + $Repo -notmatch ''^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'')'
           Replace = 'if ($false)' }
        @{ Name = 'post-sha-not-checked'
           Find = 'if ("" + $Sha -notmatch ''^[0-9a-fA-F]{7,64}$'')'
           Replace = 'if ($false)' }
        @{ Name = 'post-api-base-not-checked'
           Find = 'if ("" + $ApiBase -notmatch ''^(https://api\.github\.com|http://(127\.0\.0\.1|localhost):\d{1,5})/?$'')'
           Replace = 'if ($false)' }
        @{ Name = 'post-api-base-slash-doubled'
           Find = '$uri = $ApiBase.TrimEnd("/") + "/repos/"'
           Replace = '$uri = $ApiBase + "/repos/"' }
        @{ Name = 'sender-method-not-post'
           Find = '$req.Method = "POST"'
           Replace = '$req.Method = "PUT"' }
        @{ Name = 'sender-user-agent-not-set'
           Find = '$req.UserAgent = "" + $Headers["User-Agent"]'
           Replace = '' }
        @{ Name = 'sender-accept-not-set'
           Find = '$req.Accept = "" + $Headers["Accept"]'
           Replace = '' }
        @{ Name = 'sender-authorization-not-sent'
           Find = '$req.Headers.Add("Authorization", ("" + $Headers["Authorization"]))'
           Replace = '' }
        @{ Name = 'sender-content-type-wrong'
           Find = '$req.ContentType = "application/json"'
           Replace = '$req.ContentType = "text/plain"' }
        @{ Name = 'sender-follows-redirects'
           Find = '$req.AllowAutoRedirect = $false'
           Replace = '$req.AllowAutoRedirect = $true' }
        @{ Name = 'sender-non-2xx-is-posted'
           Find = 'if ($code -lt 200 -or $code -ge 300) { throw ("HTTP " + $code + " " + $why) }'
           Replace = '' }
        @{ Name = 'sender-loopback-proxy-bypass'
           Find = 'if ($req.RequestUri.IsLoopback) { $req.Proxy = $null }'
           Replace = ''
           Expect = 'survives'
           Reason = 'a proxy that would intercept loopback is a property of the box, not of this code; the line only keeps the suite''s stand-in out of one' }
        @{ Name = 'plan-baseline-not-said'
           Find = 'if ($true -eq (Get-HordeNightlyRowField $r "baselineSet" $false)) {'
           Replace = 'if ($false) {' }
        @{ Name = 'plan-line-not-posting-next'
           Find = '+ " decided, posting next" + $item.baselineText'
           Replace = '+ " decided" + $item.baselineText' }
        @{ Name = 'plan-no-token-sent-anyway'
           Find = 'if ("" + $i.token -eq "") { $lines += ("" + $i.line); continue }'
           Replace = '' }
        @{ Name = 'plan-baseline-lost-in-send'
           Find = '-ApiBase $ApiBase) + $i.baselineText)'
           Replace = '-ApiBase $ApiBase))' }
        @{ Name = 'status-guards-owed-nothing-with-unchecked-merges-is-success'
           Find = '-or $oddNothing -or $skipRed -gt 0'
           Replace = '-or $skipRed -gt 0' }
        @{ Name = 'status-red-unit-self-skipped-is-success'
           Find = '-or $skipRed -gt 0 -or $skipGreen'
           Replace = '-or $skipGreen' }
        @{ Name = 'status-green-unit-self-skipped-is-success'
           Find = '-or $skipGreen -gt 0 -or $skippedRed'
           Replace = '-or $skippedRed' }
        @{ Name = 'status-red-unit-skipped-for-a-need-is-success'
           Find = '-or $skippedRed -gt 0 -or $cover -gt 0)'
           Replace = '-or $cover -gt 0)' }
        @{ Name = 'status-coverage-floor-not-consulted'
           Find = '-or $skippedRed -gt 0 -or $cover -gt 0) { $state = "error" }'
           Replace = '-or $skippedRed -gt 0) { $state = "error" }'
           Expect = 'survives'
           Reason = 'a row the coverage floor names has nothing run, a unit unrun or no guards, and each of those is already an error on its own term, so this one is redundant on every row the net builds' }
        @{ Name = 'status-nothing-owed-range-ignored'
           Find = '$oddNothing = ($nothingOwed -and ($lastTip -eq "" -or $unchecked -ne 0))'
           Replace = '$oddNothing = ($nothingOwed -and $unchecked -ne 0)' }
        @{ Name = 'status-nothing-owed-unchecked-ignored'
           Find = '$oddNothing = ($nothingOwed -and ($lastTip -eq "" -or $unchecked -ne 0))'
           Replace = '$oddNothing = ($nothingOwed -and $lastTip -eq "")' }
        @{ Name = 'status-nothing-owed-unknown-count-ok'
           Find = '$unchecked = -1'
           Replace = '$unchecked = 0' }
        @{ Name = 'run-count-counts-a-self-skip'
           Find = '$v -cne "skipped" -and $v -cne "skip") { $n++ }'
           Replace = '$v -cne "skipped") { $n++ }' }
        @{ Name = 'compare-skipped-for-a-need-red-not-listed'
           Find = 'if ($v -ceq "skipped") { $skipped += $u; if ($was -ceq "red") { $skippedRed += $u }; continue }'
           Replace = 'if ($v -ceq "skipped") { $skipped += $u; continue }' }
        @{ Name = 'compare-self-skip-green-not-listed'
           Find = ' elseif ($was -ceq "green") { $skipGreen += $u }'
           Replace = '' }
        @{ Name = 'accepted-seed-never-after-marker'
           Find = 'if ($null -eq $Stored -and "" + $SeededAt -ne "") {'
           Replace = 'if ($false) {' }
        @{ Name = 'accepted-seed-again-when-set-dropped'
           Find = 'return [pscustomobject]@{ accepted = $acc; baselineSet = $false; dropped = $true }'
           Replace = 'return [pscustomobject]@{ accepted = $acc; baselineSet = $false; dropped = $false }' }
        @{ Name = 'marker-overwritten'
           Find = 'if (Test-Path -LiteralPath $f) { return }'
           Replace = '' }
        @{ Name = 'marker-empty-is-not-seeded'
           Find = 'if ($t -eq "") { return "unknown" }'
           Replace = '' }
        @{ Name = 'checked-sha-bad-line-counts'
           Find = '-cmatch ''\A[0-9a-f]{40}\z'') { $set['
           Replace = ') { $set[' }
        @{ Name = 'checked-sha-case-folded'
           Find = '$set = New-Object System.Collections.Hashtable([System.StringComparer]::Ordinal)'
           Replace = '$set = @{}' }
        @{ Name = 'unchecked-count-ignores-the-record'
           Find = 'if ($null -ne $m -and -not $Checked.ContainsKey("" + $m.sha)) { $n++ }'
           Replace = 'if ($null -ne $m) { $n++ }' }
        @{ Name = 'report-dropped-set-not-said'
           Find = 'if ($true -eq (Get-HordeNightlyRowField $r "acceptedDropped" $false)) {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-empty-unit-not-checked'
           Find = 'if ("" + $Unit -eq "") { return (& $no "the unit id is missing") }'
           Replace = ''
           Expect = 'survives'
           Reason = 'an empty id is no key of the saved verdicts, so the lookup that follows refuses it anyway' }
        @{ Name = 'accept-case-insensitive-match'
           Find = '$exact = @($State.units.Keys | Where-Object { $_ -ceq $Unit })'
           Replace = '$exact = @($State.units.Keys | Where-Object { $_ -eq $Unit })' }
        @{ Name = 'accept-case-hint-lost'
           Find = 'if ($near.Count -gt 0) { return (& $no ("''" + $Unit + "'' differs only in case from the saved unit ''" + $near[0] + "'': give the exact id")) }'
           Replace = '' }
        @{ Name = 'accept-not-red-not-checked'
           Find = 'if (("" + $State.units[$key]) -cne "red") {'
           Replace = 'if ($false) {' }
        @{ Name = 'accept-already-accepted-not-checked'
           Find = 'if ($State.acceptedReds.ContainsKey($key)) {'
           Replace = 'if ($false) {' }
        @{ Name = 'sender-timeout-ignored'
           Find = '$req.Timeout = $TimeoutSeconds * 1000'
           Replace = '$req.Timeout = 20000' }
    )
}
