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
           Find = 'if ($v -ceq "green" -or $v -ceq "red") { Write-NightlyFinished'
           Replace = 'if ($false) { Write-NightlyFinished' }
        @{ Name = "resume-does-not-say-the-carry-over"
           Find = '$Ctx.notes += $msg'
           Replace = '' }
    )
}
