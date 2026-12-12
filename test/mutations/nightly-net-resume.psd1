# Mutations of tools/NightlyNet.ps1 for the resume of a night after a restart (T-0600). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-resume.psd1
# test\test-nightly-net.ps1 must fail for every one of them.
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "resume-carries-nothing"
           Find = 'if ($Ctx.carried.ContainsKey($u)) {'
           Replace = 'if ($false -and $Ctx.carried.ContainsKey($u)) {' }
        @{ Name = "resume-ignores-the-tip"
           Find = 'if (("" + $r.tip) -cne $Ctx.tip) { $stale++; continue }'
           Replace = '' }
        @{ Name = "resume-ignores-the-night-date"
           Find = 'if (("" + $r.night) -cne $Date -or'
           Replace = 'if ($false -or' }
        @{ Name = "resume-records-no-finished-unit"
           Find = 'if (Test-NightlyRecordable -Ctx $Ctx -Verdict $v -Run $script:LastSlotRun) { Write-NightlyFinished'
           Replace = 'if ($false) { Write-NightlyFinished' }
        @{ Name = "resume-does-not-say-the-carry-over"
           Find = '$Ctx.notes += $msg'
           Replace = '' }
        @{ Name = "resume-ignores-the-repo"
           Find = ' -or ("" + $r.repo) -cne $Ctx.repo) { continue }'
           Replace = ') { continue }' }
        @{ Name = "resume-ignores-a-missing-log"
           Find = ' -or -not (Test-Path -LiteralPath (Join-Path $d.FullName $log) -PathType Leaf) -or (Get-Item -LiteralPath (Join-Path $d.FullName $log)).Length -le 0) { continue }'
           Replace = ') { continue }' }
        @{ Name = "resume-ignores-an-empty-log"
           Find = ' -or (Get-Item -LiteralPath (Join-Path $d.FullName $log)).Length -le 0) { continue }'
           Replace = ') { continue }' }
        @{ Name = "resume-records-a-wrapper-exit"
           Find = 'if ($Ctx.kind -ceq "pytest") { return ($c -eq 1) }'
           Replace = 'if ($Ctx.kind -ceq "pytest") { return $true }' }
        @{ Name = "resume-lets-an-unreadable-file-fail"
           Find = 'its units run again: " + (ConvertTo-HordeNightlyText ("" + $_.Exception.Message))); continue }'
           Replace = 'its units run again: "); throw }' }
    )
}
