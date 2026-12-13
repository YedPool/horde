# Mutations of the per-process record cache in decisions/Store.ps1 (T-0606). Run:
#   powershell -File tools\Mutate.ps1 -Spec test\mutations\decisions-cache.psd1
# Each makes the cache believe a file it should read again, or read a file it should believe;
# test\test-decisions-cache.ps1 must fail for every one. The mutants of the findings it keeps are in
# test\mutations\decisions-cache-rules.psd1.
@{
    Target = "decisions\Store.ps1"
    Suite  = "test\test-decisions-cache.ps1"
    Mutations = @(
        @{ Name = "file-believed-whatever-it-looks-like"
           Find = 'if ($null -ne $hit -and $hit.settled -and $hit.size -eq $size -and $hit.ticks -eq $ticks)'
           Replace = 'if ($null -ne $hit)' }
        @{ Name = "size-not-compared"
           Find = '$hit.settled -and $hit.size -eq $size -and $hit.ticks -eq $ticks)'
           Replace = '$hit.settled -and $hit.ticks -eq $ticks)' }
        @{ Name = "write-time-not-compared"
           Find = '$hit.settled -and $hit.size -eq $size -and $hit.ticks -eq $ticks)'
           Replace = '$hit.settled -and $hit.size -eq $size)' }
        @{ Name = "fresh-file-trusted"
           Find = 'settled = (($now - $ticks) -gt $RacyTicks)'
           Replace = 'settled = $true' }
        @{ Name = "racy-window-not-converted-to-ticks"
           Find = '$racyTicks = [long](Get-HordeDecisionSetting -Name "decisions.store.cacheRacyMs") * [long]10000'
           Replace = '$racyTicks = [long](Get-HordeDecisionSetting -Name "decisions.store.cacheRacyMs")' }
        @{ Name = "folder-limit-ignored"
           Find = '-ge $cacheMaxFolders) { $script:HordeDecisionRecordCache = @{} }'
           Replace = '-ge 1000000) { $script:HordeDecisionRecordCache = @{} }' }
        @{ Name = "unreadable-record-kept-as-read"
           Find = 'if ($size -ge 0 -and $read.kind -ceq "ok") {'
           Replace = 'if ($size -ge 0) {' }
        @{ Name = "own-write-not-forgotten"
           Find = 'if ($null -ne $own) { $own.Remove([System.IO.Path]::GetFileName($recPath)) }'
           Replace = '' }
        @{ Name = "cache-key-drops-the-folder"
           Find = '$cacheKey = Get-HordeDecisionRecordCacheKey -Root $Root'
           Replace = '$cacheKey = "one-for-every-folder"' }
        @{ Name = "nothing-ever-read-twice-is-kept"
           Find = '$script:HordeDecisionRecordCache[$cacheKey] = $seen'
           Replace = '' }
    )
}
