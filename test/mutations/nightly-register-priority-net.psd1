# Mutations of tools/nightly/Register-NightlyTask.ps1 (T-0605). Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-register-priority-net.psd1
# test\test-nightly-register-priority.ps1 registers into a throwaway scheduler folder and reads the priority back.
@{
    Target = "tools\nightly\Register-NightlyTask.ps1"
    Suite  = "test\test-nightly-register-priority.ps1"
    Environment = @{ HORDE_FAIL_FAST = "1" }
    Mutations = @(
        @{ Name = "priority-dropped-from-the-settings"
           Find = ' -Priority 4'
           Replace = '' }
        @{ Name = "priority-line-dropped-from-the-dry-run"
           Find = 'Write-Host "priority: 4 (normal;'
           Replace = 'Write-Host "(normal;' }
    )
}
