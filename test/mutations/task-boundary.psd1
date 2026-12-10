# Mutations of core/TaskBoundary.ps1, the one builder of repeating task triggers (T-0588, after T-0397). Run:
#   powershell -File tools\Mutate.ps1 -Spec test\mutations\task-boundary.psd1
# test\test-task-boundary.ps1 must fail a check for every one. Every find string occurs once.
@{
    Target = "core\TaskBoundary.ps1"
    Suite  = "test\test-task-boundary.ps1"
    Mutations = @(
        @{ Name = "offset-kept"
           Find = '$trigger.StartBoundary = Get-HordeTaskWallClockBoundary -Time $parts["At"]'
           Replace = '$null = $parts["At"]' }
        @{ Name = "formatter-writes-offset"
           Find = '"yyyy-MM-dd''T''HH:mm:ss"'
           Replace = '"yyyy-MM-dd''T''HH:mm:sszzz"' }
        @{ Name = "duration-dropped"
           Find = 'if ($DurationDays -gt 0) {'
           Replace = 'if ($false) {' }
        @{ Name = "start-delay-ignored"
           Find = '(Get-Date).AddMinutes($StartAfterMinutes)'
           Replace = '(Get-Date)' }
    )
}
