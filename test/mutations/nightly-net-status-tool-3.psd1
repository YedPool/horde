# Mutations (part 3 of 3, split so each run fits the local gate) of tools/NightlyNet.ps1's commit-status stage (T-0562): when the night posts, that the report says what was decided and then what happened,
# and that the state carries the accepted reds. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-status-tool-3.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = 'status-guards-nothing-owed-lost'
           Find = '$st = $gAns.state'
           Replace = '$st = $(if ($gAns.state -ceq "nothing owed") { "green" } else { $gAns.state })' }
        @{ Name = 'status-guards-sha-lost'
           Find = 'text = $text; sha = $gAns.sha }'
           Replace = 'text = $text }' }
        @{ Name = 'status-acceptance-not-saved'
           Find = '-Date $Date -AcceptedReds $Row.acceptedReds'
           Replace = '-Date $Date' }
    )
}
