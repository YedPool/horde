# Mutations of test/lib/Browser.ps1's SETTLE after the stop (T-0584). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\test-browser-settle.psd1
# test\test-browser-settle.ps1 must fail for each.
@{
    Target = "test\lib\Browser.ps1"
    Suite  = "test\test-browser-settle.ps1"
    Mutations = @(
        @{ Name = "no-wait-for-the-instrument"
           Find = 'while ($seen.Count -gt 0 -and $settle.Elapsed.TotalSeconds -lt $deadline) {'
           Replace = 'while ($false) {' }
        @{ Name = "a-process-still-listed-is-not-reported"
           Find = 'if ($seen.Count -gt 0) { $left = [Math]::Max([int]$left, $seen.Count);'
           Replace = 'if ($false) { $left = [Math]::Max([int]$left, $seen.Count);' }
        @{ Name = "the-ids-are-not-named"
           Find = '$leftIds = "" + ($seen -join ",")'
           Replace = '$leftIds = ""' }
        @{ Name = "the-wait-has-no-deadline"
           Find = '$settle.Elapsed.TotalSeconds -lt $deadline)'
           Replace = '$settle.Elapsed.TotalSeconds -lt 15)' }
    )
}
