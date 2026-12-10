# Mutations of test/lib/Browser.ps1's SETTLE after the stop (T-0584 and its follow-up). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\test-browser-settle.psd1
# test\test-browser-settle.ps1 must fail for each.
@{
    Target = "test\lib\Browser.ps1"
    Suite  = "test\test-browser-settle.ps1"
    Mutations = @(
        @{ Name = "no-wait-for-the-instrument"
           Find = 'if ($settle.Elapsed.TotalSeconds -ge $deadline) { break }'
           Replace = 'break' }
        @{ Name = "a-process-still-listed-is-not-reported"
           Find = 'if ($seen.Count -gt 0) { $left = [Math]::Max([int]$left, $seen.Count);'
           Replace = 'if ($false) { $left = [Math]::Max([int]$left, $seen.Count);' }
        @{ Name = "the-ids-are-not-named"
           Find = '$leftIds = "" + ($seen -join ",")'
           Replace = '$leftIds = ""' }
        @{ Name = "the-wait-has-no-deadline"
           Find = 'if ($settle.Elapsed.TotalSeconds -ge $deadline) { break }'
           Replace = 'if ($settle.Elapsed.TotalSeconds -ge 15) { break }' }
        @{ Name = "a-failed-listing-is-read-as-empty"
           Find = '$listErr = "" + $script:HordeTestBrowserListError'
           Replace = '$listErr = ""' }
        @{ Name = "a-listing-that-throws-is-read-as-empty"
           Find = '} catch { $seen = @(); $listErr = "" + $_.Exception.Message }'
           Replace = '} catch { $seen = @(); $listErr = "" }' }
        @{ Name = "a-failed-listing-is-not-counted-as-left"
           Find = 'if ($listErr -ne "") { $left = [Math]::Max([int]$left, 1);'
           Replace = 'if ($listErr -ne "") { $left = [Math]::Max([int]$left, 0);' }
        @{ Name = "a-failed-listing-is-not-said"
           Find = '$extra += ("process listing failed: " + $listErr)'
           Replace = '$extra += ""' }
        @{ Name = "a-failed-listing-is-not-polled-again"
           Find = 'if ($seen.Count -eq 0 -and $listErr -eq "") { break }'
           Replace = 'if ($seen.Count -eq 0) { break }' }
        @{ Name = "a-setting-that-is-not-a-number-throws"
           Find = '[ref]$parsed) -and -not [double]::IsNaN($parsed)'
           Replace = '[ref]$parsed) -and $(throw "not a number") -and -not [double]::IsNaN($parsed)' }
        @{ Name = "a-bad-setting-is-not-said"
           Find = 'is not a number, used 10")'
           Replace = '")' }
    )
}
